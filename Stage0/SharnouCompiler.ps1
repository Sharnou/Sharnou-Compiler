[CmdletBinding()]
param(
    [Parameter(Mandatory = $false, Position = 0)]
    [string] $Source = '',
    [Parameter(Mandatory = $false, Position = 1)]
    [string] $Output = '',
    [Parameter(Mandatory = $false)]
    [string] $EmitIRPath = '',
    [Parameter(Mandatory = $false)]
    [string] $VerifyIRJsonPath = '',
    [string] $CompileIRJsonPath = '',
    [string] $OutputExe = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Registries exist before -VerifyIRJsonPath is dispatched.
$script:StructTypes = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$script:Functions = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$script:Builtins = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)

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
            if (@('<=', '>=', '==', '!=', '&&', '||', '->', '..') -contains $pair) {
                Add-Token -Kind 'Symbol' -Text $pair -Value $pair -Line $line -Column $column
                $i += 2; $column += 2; continue
            }
        }
        if ('+-*/=();{},<>!:[] .&'.Contains([string]$ch) -and $ch -ne ' ') {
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
    param([string] $Kind, [string] $Type, [object] $Value = $null, [string] $Name = '', [int] $Slot = -1, [string] $Operator = '', [object] $Left = $null, [object] $Right = $null, [object] $Operand = $null, [object[]] $Arguments = @(), [object[]] $Statements = @(), [string] $Builtin = '', [int] $Line = 1, [int] $Column = 1, [bool] $ByReference = $false, [object] $BorrowOrigin = $null, [object] $BorrowOwner = $null, [object] $Symbol = $null)
    return [pscustomobject]@{ Kind = $Kind; Type = $Type; Value = $Value; Name = $Name; Slot = $Slot; Operator = $Operator; Left = $Left; Right = $Right; Operand = $Operand; Arguments = $Arguments; Statements = $Statements; Builtin = $Builtin; Line = $Line; Column = $Column; ByReference=$ByReference; BorrowOrigin=$BorrowOrigin; BorrowOwner=$BorrowOwner; Symbol=$Symbol }
}
function New-Statement {
    param([string] $Kind, [string] $Name = '', [string] $Type = '', [int] $Slot = -1, [object] $Expression = $null, [object] $IndexExpression = $null, [object] $ValueExpression = $null, [object] $Target = $null, [object[]] $Statements = @(), [object[]] $ElseStatements = @(), [int] $Line = 1, [int] $Column = 1)
    return [pscustomobject]@{ Kind = $Kind; Name = $Name; Type = $Type; Slot = $Slot; Expression = $Expression; IndexExpression = $IndexExpression; ValueExpression = $ValueExpression; Target = $Target; Statements = $Statements; ElseStatements = $ElseStatements; Line = $Line; Column = $Column }
}
function New-IntegerNode { param([object] $Value, [int] $Line, [int] $Column, [string] $Type = 'Integer') return (New-AstNode -Kind 'Integer' -Type $Type -Value $Value -Line $Line -Column $Column) }
function New-BooleanNode { param([bool] $Value, [int] $Line, [int] $Column) return (New-AstNode -Kind 'Boolean' -Type 'Boolean' -Value $Value -Line $Line -Column $Column) }
function New-StringNode { param([string] $Value, [int] $Line, [int] $Column) return (New-AstNode -Kind 'String' -Type 'String' -Value $Value -Line $Line -Column $Column) }
function Resolve-TypeName {
    param([string] $Name, [int] $Line = 1, [int] $Column = 1)
    switch -CaseSensitive ($Name) {
        'Integer' { return 'Integer' }
        'Boolean' { return 'Boolean' }
        'String' { return 'String' }
        'Int8' { return 'Int8' }
        'UInt8' { return 'UInt8' }
        'Byte' { return 'UInt8' }
        'Int16' { return 'Int16' }
        'UInt16' { return 'UInt16' }
        'Int32' { return 'Int32' }
        'UInt32' { return 'UInt32' }
        'Int64' { return 'Int64' }
        'UInt64' { return 'UInt64' }
        default { if($null -ne $script:StructTypes -and $script:StructTypes.ContainsKey($Name) -and $script:StructTypes[$Name].State -eq 'Complete'){return $Name}; Throw-SourceError -Line $Line -Column $Column -Message ("Unknown primitive type '{0}' or struct type not previously defined." -f $Name) }
    }
}
function Get-PrimitiveTypeInfo {
    param([string] $Type)
    switch -CaseSensitive ($Type) {
        'Integer' { return [pscustomobject]@{ Numeric=$true; Size=4; Signed=$true; Boolean=$false } }
        'Boolean' { return [pscustomobject]@{ Numeric=$false; Size=4; Signed=$false; Boolean=$true } }
        'Int8' { return [pscustomobject]@{ Numeric=$true; Size=1; Signed=$true; Boolean=$false } }
        'UInt8' { return [pscustomobject]@{ Numeric=$true; Size=1; Signed=$false; Boolean=$false } }
        'Int16' { return [pscustomobject]@{ Numeric=$true; Size=2; Signed=$true; Boolean=$false } }
        'UInt16' { return [pscustomobject]@{ Numeric=$true; Size=2; Signed=$false; Boolean=$false } }
        'Int32' { return [pscustomobject]@{ Numeric=$true; Size=4; Signed=$true; Boolean=$false } }
        'UInt32' { return [pscustomobject]@{ Numeric=$true; Size=4; Signed=$false; Boolean=$false } }
        'Int64' { return [pscustomobject]@{ Numeric=$true; Size=8; Signed=$true; Boolean=$false } }
        'UInt64' { return [pscustomobject]@{ Numeric=$true; Size=8; Signed=$false; Boolean=$false } }
        default { return $null }
    }
}
function Test-NumericType {
    param([string] $Type)
    $info = Get-PrimitiveTypeInfo -Type $Type
    return ($null -ne $info -and [bool]$info.Numeric)
}

function Test-StructType { param([string] $Type) return ($null -ne $script:StructTypes -and $script:StructTypes.ContainsKey($Type) -and $script:StructTypes[$Type].State -eq 'Complete') }
function Get-LanguageTypeInfo { param([string] $Type) $p=Get-PrimitiveTypeInfo -Type $Type;if($null -ne $p){return [pscustomobject]@{Size=[int]$p.Size;Alignment=[int]$p.Size;IsStruct=$false}};if($Type -eq 'String' -or (Test-DescriptorType -Type $Type)){return [pscustomobject]@{Size=16;Alignment=8;IsStruct=$false}};if(Test-PointerType -Type $Type){return [pscustomobject]@{Size=8;Alignment=8;IsStruct=$false}};if(Test-StructType -Type $Type){$l=$script:StructTypes[$Type];return [pscustomobject]@{Size=[int]$l.Size;Alignment=[int]$l.Alignment;IsStruct=$true}};return $null }
function Test-StructLValue { param([object] $Node) return ($null -ne $Node -and $Node.Kind -in @('Variable','StructField','Dereference') -and (Test-StructType -Type $Node.Type)) }
function Collect-StructDeclarations {
 param([object] $Module)
 $tokens=$Module.Tokens;$i=[int]$Module.BodyStartIndex;$depth=0
 while($i -lt $tokens.Length -and $tokens[$i].Kind -ne 'EOF'){
  $t=$tokens[$i]
  if($depth -eq 0 -and $t.Kind -eq 'Identifier' -and $t.Text -ceq 'struct'){
   $st=$t;$i++;if($i -ge $tokens.Length -or $tokens[$i].Kind -ne 'Identifier'){$script:SourceDisplay=$Module.Path;Throw-SourceError -Line $st.Line -Column $st.Column -Message 'Expected a struct name after struct.'}
   $nt=$tokens[$i];$name=[string]$nt.Text;$i++
   if($script:StructTypes.ContainsKey($name)){$script:SourceDisplay=$Module.Path;Throw-SourceError -Line $nt.Line -Column $nt.Column -Message ("Struct '{0}' is already defined." -f $name)}
   if($i -ge $tokens.Length -or $tokens[$i].Text -cne '{'){$script:SourceDisplay=$Module.Path;Throw-SourceError -Line $nt.Line -Column $nt.Column -Message "Expected '{' after struct name."}
   $layout=[pscustomobject]@{Name=$name;Fields=[System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal);OrderedFields=[System.Collections.Generic.List[object]]::new();Size=0;Alignment=1;State='Defining';Line=$nt.Line;Column=$nt.Column;ModulePath=$Module.Path}
   $script:StructTypes.Add($name,$layout);$i++;$offset=0;$maxAlign=1
   while($i -lt $tokens.Length -and $tokens[$i].Text -cne '}'){
    $ft=$tokens[$i];if($ft.Kind -ne 'Identifier'){$script:SourceDisplay=$Module.Path;Throw-SourceError -Line $ft.Line -Column $ft.Column -Message 'Expected a field name in struct declaration.'}
    $fn=[string]$ft.Text;if($layout.Fields.ContainsKey($fn)){$script:SourceDisplay=$Module.Path;Throw-SourceError -Line $ft.Line -Column $ft.Column -Message ("Duplicate field '{0}' in struct '{1}'." -f $fn,$name)}
    $i++;if($i -ge $tokens.Length -or $tokens[$i].Text -cne ':'){$script:SourceDisplay=$Module.Path;Throw-SourceError -Line $ft.Line -Column $ft.Column -Message "Expected ':' after struct field name."};$i++
    if($i -ge $tokens.Length -or $tokens[$i].Kind -ne 'Identifier'){$bad=$tokens[[Math]::Min($i,$tokens.Length-1)];$script:SourceDisplay=$Module.Path;Throw-SourceError -Line $bad.Line -Column $bad.Column -Message 'Expected a primitive or previously defined struct field type.'}
    $tt=$tokens[$i];$i++;$raw=[string]$tt.Text;$type=if($raw -ceq 'Byte'){'UInt8'}else{$raw};$pi=Get-PrimitiveTypeInfo -Type $type
    if($null -ne $pi){$size=[int]$pi.Size;$align=[int]$pi.Size}
    elseif($script:StructTypes.ContainsKey($type)){
     $nested=$script:StructTypes[$type]
     if($nested.State -ne 'Complete'){$script:SourceDisplay=$Module.Path;if($type -ceq $name){Throw-SourceError -Line $tt.Line -Column $tt.Column -Message ("Recursive struct '{0}' has infinite size through field '{1}'." -f $name,$fn)};Throw-SourceError -Line $tt.Line -Column $tt.Column -Message ("Struct field type '{0}' is not complete before '{1}'." -f $type,$name)}
     $size=[int]$nested.Size;$align=[int]$nested.Alignment
    }else{$script:SourceDisplay=$Module.Path;Throw-SourceError -Line $tt.Line -Column $tt.Column -Message ("Unknown or not-yet-defined struct field type '{0}'." -f $raw)}
    if($align -gt $maxAlign){$maxAlign=$align};$offset=Align-Up -Value $offset -Alignment $align
    $field=[pscustomobject]@{Name=$fn;Type=$type;Offset=[int]$offset;Size=$size;Alignment=$align;Line=$ft.Line;Column=$ft.Column;TypeLine=$tt.Line;TypeColumn=$tt.Column}
    $layout.Fields.Add($fn,$field);$layout.OrderedFields.Add($field);$offset += $size
    if($i -ge $tokens.Length -or $tokens[$i].Text -cne ';'){$bad=$tokens[[Math]::Min($i,$tokens.Length-1)];$script:SourceDisplay=$Module.Path;Throw-SourceError -Line $bad.Line -Column $bad.Column -Message "Expected ';' after struct field declaration."};$i++
   }
   if($i -ge $tokens.Length -or $tokens[$i].Text -cne '}'){$script:SourceDisplay=$Module.Path;Throw-SourceError -Line $nt.Line -Column $nt.Column -Message ("Unterminated struct '{0}'." -f $name)}
   $i++;if($i -lt $tokens.Length -and $tokens[$i].Text -ceq ';'){$i++};$layout.Alignment=$maxAlign;$layout.Size=[int](Align-Up -Value $offset -Alignment $maxAlign);if($layout.Size -eq 0){$layout.Size=$maxAlign};$layout.State='Complete';continue
  }
  if($t.Text -ceq '{'){$depth++}elseif($t.Text -ceq '}'){$depth--};$i++
 }
}
function Parse-StructFieldSuffix {
 param([object] $BaseNode,[bool] $FirstDotConsumed = $false)
 $current=$BaseNode;$first=$FirstDotConsumed
 while($first -or (Test-CurrentText '.')){
  if(-not $first){Move-NextToken|Out-Null};$first=$false
  $ft=Get-CurrentToken;$type=[string]$current.Type
  if(-not (Test-StructType -Type $type)){Throw-SourceError -Line $ft.Line -Column $ft.Column -Message ("Type '{0}' has no fields; cannot access '{1}'." -f $type,$ft.Text)}
  $layout=$script:StructTypes[$type]
  if($ft.Kind -ne 'Identifier' -or -not $layout.Fields.ContainsKey([string]$ft.Text)){Throw-SourceError -Line $ft.Line -Column $ft.Column -Message ("Unknown field '{0}' on struct '{1}'." -f $ft.Text,$type)}
  $field=$layout.Fields[[string]$ft.Text]
  $current=New-AstNode -Kind 'StructField' -Type ([string]$field.Type) -Name $current.Name -Slot $current.Slot -Value ([int]$field.Offset) -ByReference ([bool]$current.ByReference) -BorrowOrigin $current.BorrowOrigin -BorrowOwner $current.BorrowOwner -Left $current -Symbol $current.Symbol -Line $ft.Line -Column $ft.Column
  Move-NextToken|Out-Null
 }
 return $current
}
function Parse-StructLiteral {
 param([string] $TypeName,[object] $TypeToken)
 $layout=$script:StructTypes[$TypeName];$null=Expect-Text -Text '{' -Description "'{' after struct type"
 $values=[System.Collections.Generic.List[object]]::new();$seen=[System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
 while(-not (Test-CurrentText '}')){
  $ft=Get-CurrentToken;if($ft.Kind -ne 'Identifier'){Throw-SourceError -Line $ft.Line -Column $ft.Column -Message 'Expected a field name in struct initializer.'}
  $fn=[string]$ft.Text;if(-not $layout.Fields.ContainsKey($fn)){Throw-SourceError -Line $ft.Line -Column $ft.Column -Message ("Unknown initializer field '{0}' for struct '{1}'." -f $fn,$TypeName)}
  if(-not $seen.Add($fn)){Throw-SourceError -Line $ft.Line -Column $ft.Column -Message ("Duplicate initializer for field '{0}'." -f $fn)}
  $field=$layout.Fields[$fn];Move-NextToken|Out-Null;$null=Expect-Text -Text ':' -Description "':' after initializer field";$value=Parse-Expression
  if($value.Type -ne $field.Type){Throw-SourceError -Line $value.Line -Column $value.Column -Message ("Field '{0}' requires {1}, not {2}." -f $fn,$field.Type,$value.Type)}
  if((Test-StructType -Type $field.Type) -and -not (Test-StructLValue -Node $value) -and $value.Kind -ne 'StructLiteral'){Throw-SourceError -Line $value.Line -Column $value.Column -Message ("Nested field '{0}' requires a struct variable or literal." -f $fn)}
  $values.Add([pscustomobject]@{Name=$fn;Type=$field.Type;Offset=[int]$field.Offset;Size=[int]$field.Size;Expression=$value;Line=$ft.Line;Column=$ft.Column})
  if(Test-CurrentText ','){Move-NextToken|Out-Null;if(Test-CurrentText '}'){break};continue};break
 }
 $null=Expect-Text -Text '}' -Description "'}' after struct initializer"
 return (New-AstNode -Kind 'StructLiteral' -Type $TypeName -Arguments ($values.ToArray()) -Line $TypeToken.Line -Column $TypeToken.Column)
}

function Test-ArrayType { param([string] $Type) return ($Type -ceq 'Array<UInt8>' -or $Type -ceq 'Array<Int64>') }
function Test-PointerType { param([string] $Type) return ($Type -match '^Ptr<([^<>]+)>$') }
function Test-SliceType { param([string] $Type) return ($Type -match '^Slice<([^<>]+)>$') }
function Get-PointerElementType { param([string] $Type) if(Test-PointerType -Type $Type){return $Type.Substring(4,$Type.Length-5)};return $null }
function Get-SliceElementType { param([string] $Type) if(Test-SliceType -Type $Type){return $Type.Substring(6,$Type.Length-7)};return $null }
function Get-ArrayElementType {
    param([string] $Type)
    switch -CaseSensitive ($Type) {
        'Array<UInt8>' { return 'UInt8' }
        'Array<Int64>' { return 'Int64' }
        default { return $null }
    }
}
function Test-DescriptorType { param([string] $Type) return ((Test-ArrayType -Type $Type) -or (Test-SliceType -Type $Type)) }
function Get-DescriptorElementType {
    param([string] $Type)
    if(Test-ArrayType -Type $Type){return (Get-ArrayElementType -Type $Type)}
    if(Test-SliceType -Type $Type){return (Get-SliceElementType -Type $Type)}
    return $null
}
function Resolve-TypeFromTokenArray {
    param([object[]] $Tokens,[int] $Index,[string] $Path = '')
    $t=$Tokens[$Index]
    if($t.Kind -ne 'Identifier'){ $script:SourceDisplay=$Path;Throw-SourceError -Line $t.Line -Column $t.Column -Message 'Expected a type name.' }
    $name=[string]$t.Text
    if($name -ceq 'Ptr' -or $name -ceq 'Slice'){
        if(($Index+3) -ge $Tokens.Length -or $Tokens[$Index+1].Text -cne '<' -or $Tokens[$Index+2].Kind -ne 'Identifier' -or $Tokens[$Index+3].Text -cne '>'){
            $script:SourceDisplay=$Path;Throw-SourceError -Line $t.Line -Column $t.Column -Message ("Expected {0}<PrimitiveOrStruct>." -f $name)
        }
        $element=[string]$Tokens[$Index+2].Text
        $script:SourceDisplay=$Path
        $resolved=Resolve-TypeName -Name $element -Line $Tokens[$Index+2].Line -Column $Tokens[$Index+2].Column
        if($resolved -eq 'String'){
            Throw-SourceError -Line $Tokens[$Index+2].Line -Column $Tokens[$Index+2].Column -Message 'Ptr<T> and Slice<T> require a concrete primitive or a defined struct element type.'
        }
        if($name -ceq 'Slice' -and $resolved -notin @('UInt8','Int64')){
            Throw-SourceError -Line $Tokens[$Index+2].Line -Column $Tokens[$Index+2].Column -Message 'Slice<T> currently requires Byte/UInt8 or Int64 heap-array elements.'
        }
        return [pscustomobject]@{Type=("{0}<{1}>" -f $name,$resolved);NextIndex=($Index+4)}
    }
    $base=Resolve-TypeName -Name $name -Line $t.Line -Column $t.Column
    $next=$Index+1
    if($next -lt $Tokens.Length -and $Tokens[$next].Text -ceq '['){
        if(($next+1) -ge $Tokens.Length -or $Tokens[$next+1].Text -cne ']'){
            $script:SourceDisplay=$Path;Throw-SourceError -Line $Tokens[$next].Line -Column $Tokens[$next].Column -Message "Expected ']' in array type."
        }
        if($base -notin @('UInt8','Int64')){$script:SourceDisplay=$Path;Throw-SourceError -Line $t.Line -Column $t.Column -Message 'Only Byte[]/UInt8[] and Int64[] array element types are supported.'}
        return [pscustomobject]@{Type=("Array<{0}>" -f $base);NextIndex=($next+2)}
    }
    return [pscustomobject]@{Type=$base;NextIndex=$next}
}
function Resolve-DeclaredTypeFromCurrent {
    $parsed=Resolve-TypeFromTokenArray -Tokens $script:Tokens -Index $script:TokenIndex -Path $script:SourceDisplay
    $script:TokenIndex=[int]$parsed.NextIndex
    return [string]$parsed.Type
}
function Convert-ConstantToPrimitive {
    param([object] $Value, [string] $TargetType, [bool] $Truncate, [int] $Line, [int] $Column)
    $info = Get-PrimitiveTypeInfo -Type $TargetType
    if ($null -eq $info -or -not $info.Numeric) { Throw-SourceError -Line $Line -Column $Column -Message ("Type '{0}' is not a numeric cast target." -f $TargetType) }
    $n = [System.Numerics.BigInteger]::Parse([string]$Value, [System.Globalization.CultureInfo]::InvariantCulture)
    $bits = [int]($info.Size * 8)
    $modulus = [System.Numerics.BigInteger]::One -shl $bits
    if ($Truncate) {
        $n = (($n % $modulus) + $modulus) % $modulus
        if ($info.Signed -and $n -ge ($modulus / 2)) { $n -= $modulus }
    } else {
        if ($info.Signed) {
            $minimum = -([System.Numerics.BigInteger]::One -shl ($bits - 1))
            $maximum = ([System.Numerics.BigInteger]::One -shl ($bits - 1)) - 1
        } else {
            $minimum = [System.Numerics.BigInteger]::Zero
            $maximum = $modulus - 1
        }
        if ($n -lt $minimum -or $n -gt $maximum) { Throw-SourceError -Line $Line -Column $Column -Message ("Checked cast to {0} is out of range." -f $TargetType) }
    }
    if ($info.Size -eq 8 -and -not $info.Signed) { return [UInt64]$n }
    if ($info.Size -eq 8) { return [Int64]$n }
    return [Int64]$n
}
function Normalize-PrimitiveType {
    param([string] $Type)
    return (Resolve-TypeName -Name $Type)
}
function Push-Scope {
    $script:Scopes.Add([System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal))
    if($null -eq $script:ScopeBorrowStack){$script:ScopeBorrowStack=[System.Collections.Generic.List[object]]::new()}
    $script:ScopeBorrowStack.Add([System.Collections.Generic.List[object]]::new())
}
function Pop-Scope {
    if ($script:Scopes.Count -le 0) { throw 'Internal scope underflow.' }
    if($null -ne $script:ScopeBorrowStack -and $script:ScopeBorrowStack.Count -gt 0){
        $registrations=$script:ScopeBorrowStack[$script:ScopeBorrowStack.Count-1]
        foreach($borrowSymbol in $registrations){
            if($null -ne $borrowSymbol.BorrowOwner -and [int]$borrowSymbol.BorrowOwner.BorrowCount -gt 0){$borrowSymbol.BorrowOwner.BorrowCount--}
        }
        $script:ScopeBorrowStack.RemoveAt($script:ScopeBorrowStack.Count-1)
    }
    $script:Scopes.RemoveAt($script:Scopes.Count - 1)
}
function Register-BorrowBinding {
    param([object] $BorrowSymbol)
    if($null -ne $BorrowSymbol.BorrowOwner -and -not [bool]$BorrowSymbol.BorrowRegistered){
        $BorrowSymbol.BorrowOwner.BorrowCount=[int]$BorrowSymbol.BorrowOwner.BorrowCount+1
        if($script:ScopeBorrowStack.Count -gt 0){
            $script:ScopeBorrowStack[$script:ScopeBorrowStack.Count-1].Add($BorrowSymbol)
            $BorrowSymbol.BorrowRegistrationDepth=$script:ScopeBorrowStack.Count-1
        }
        $BorrowSymbol.BorrowRegistered=$true
    }
}
function Unregister-BorrowBinding {
    param([object] $BorrowSymbol)
    if($null -ne $BorrowSymbol -and [bool]$BorrowSymbol.BorrowRegistered){
        if($null -ne $BorrowSymbol.BorrowOwner -and [int]$BorrowSymbol.BorrowOwner.BorrowCount -gt 0){$BorrowSymbol.BorrowOwner.BorrowCount--}
        $depth=[int]$BorrowSymbol.BorrowRegistrationDepth
        if($depth -ge 0 -and $depth -lt $script:ScopeBorrowStack.Count){$null=$script:ScopeBorrowStack[$depth].Remove($BorrowSymbol)}
        $BorrowSymbol.BorrowRegistered=$false;$BorrowSymbol.BorrowOwner=$null
    }
}
function Assert-BorrowScope {
    param([object] $BorrowInfo,[int] $DestinationScopeDepth,[int] $Line,[int] $Column,[bool] $Returning = $false)
    if($null -ne $BorrowInfo.Origin){
        $origin=$BorrowInfo.Origin
        if($Returning -or [int]$origin.ScopeDepth -gt $DestinationScopeDepth){
            Throw-SourceError -Line $Line -Column $Column -Message ("Pointer or Slice borrow escapes stack-local '{0}' lifetime." -f $origin.Name)
        }
    }
    if($null -ne $BorrowInfo.Owner -and [int]$BorrowInfo.Owner.ScopeDepth -gt $DestinationScopeDepth){
        if(-not ($Returning -and [bool]$BorrowInfo.Owner.OwnedBuffer)){
            Throw-SourceError -Line $Line -Column $Column -Message ("Pointer or Slice borrow escapes owned buffer '{0}' lexical lifetime." -f $BorrowInfo.Owner.Name)
        }
    }
}
function Assert-VariableUsable {
    param([object] $Symbol,[int] $Line,[int] $Column)
    if($null -ne $Symbol -and [bool]$Symbol.Moved){Throw-SourceError -Line $Line -Column $Column -Message ("Owned buffer '{0}' was moved and cannot be used again." -f $Symbol.Name)}
}
function Assert-OwnerNotBorrowed {
    param([object] $Symbol,[int] $Line,[int] $Column)
    if($null -ne $Symbol -and [int]$Symbol.BorrowCount -gt 0){
        Throw-SourceError -Line $Line -Column $Column -Message ("Owned buffer '{0}' cannot be mutated or moved while a Ptr<T> or Slice<T> borrow is live." -f $Symbol.Name)
    }
}
function Get-ExpressionBorrowInfo {
    param([object] $Node)
    if($null -eq $Node){return [pscustomobject]@{Origin=$null;Owner=$null}}
    if($null -ne $Node.BorrowOrigin -or $null -ne $Node.BorrowOwner){return [pscustomobject]@{Origin=$Node.BorrowOrigin;Owner=$Node.BorrowOwner}}
    if($Node.Kind -eq 'AddressOf'){
        $target=$Node.Operand
        if($target.Kind -eq 'Variable'){return [pscustomobject]@{Origin=$target.Symbol;Owner=$null}}
        if($target.Kind -eq 'StructField'){return (Get-ExpressionBorrowInfo -Node $target.Left)}
        if($target.Kind -eq 'Index'){
            if($target.Left.Kind -eq 'Variable' -and (Test-ArrayType -Type $target.Left.Type)){return [pscustomobject]@{Origin=$null;Owner=$target.Left.Symbol}}
            return (Get-ExpressionBorrowInfo -Node $target.Left)
        }
        if($target.Kind -eq 'Dereference'){return (Get-ExpressionBorrowInfo -Node $target.Operand)}
    }
    if($Node.Kind -eq 'SliceRange'){
        if($Node.Left.Kind -eq 'Variable' -and (Test-ArrayType -Type $Node.Left.Type)){return [pscustomobject]@{Origin=$null;Owner=$Node.Left.Symbol}}
        return (Get-ExpressionBorrowInfo -Node $Node.Left)
    }
    if($Node.Kind -eq 'Variable'){
        if(Test-ArrayType -Type $Node.Type){return [pscustomobject]@{Origin=$null;Owner=$Node.Symbol}}
        if((Test-PointerType -Type $Node.Type) -or (Test-SliceType -Type $Node.Type)){return [pscustomobject]@{Origin=$Node.BorrowOrigin;Owner=$Node.BorrowOwner}}
        return [pscustomobject]@{Origin=$Node.Symbol;Owner=$null}
    }
    if($Node.Kind -eq 'StructField'){return (Get-ExpressionBorrowInfo -Node $Node.Left)}
    if($Node.Kind -eq 'Dereference'){return (Get-ExpressionBorrowInfo -Node $Node.Operand)}
    return [pscustomobject]@{Origin=$null;Owner=$null}
}
function Find-Variable {
    param([string] $Name)
    for ($i = $script:Scopes.Count - 1; $i -ge 0; $i--) { if ($script:Scopes[$i].ContainsKey($Name)) { return $script:Scopes[$i][$Name] } }
    return $null
}
function Declare-Variable {
    param([string] $Name, [string] $Type, [int] $Line, [int] $Column, [bool] $ByReference = $false)
    if ($script:Scopes.Count -eq 0) { throw 'Internal parser error: no active lexical scope.' }
    $scope = $script:Scopes[$script:Scopes.Count - 1]
    if ($scope.ContainsKey($Name)) { Throw-SourceError -Line $Line -Column $Column -Message ("Variable '{0}' is already declared in this scope." -f $Name) }
    $slot = [int]$script:ActiveContext.SlotCount; $info=Get-LanguageTypeInfo -Type $Type
    if($null -eq $info){Throw-SourceError -Line $Line -Column $Column -Message ("Unknown variable type '{0}'." -f $Type)}
    $units=1;if($info.IsStruct -and -not $ByReference){$units=[Math]::Max(1,[int][Math]::Ceiling([double]$info.Size/16.0))}
    $symbol = [pscustomobject]@{ Name = $Name; Type = $Type; Slot = $slot; ByReference=$ByReference; Size=[int]$info.Size; Alignment=[int]$info.Alignment; Units=$units; BorrowOrigin=$null; BorrowOwner=$null; BorrowCount=0; BorrowRegistered=$false; BorrowRegistrationDepth=-1; OwnedBuffer=$false; Moved=$false; IsParameter=$false; BlockDepth=[int]$script:BlockDepth; ScopeDepth=[int]$script:Scopes.Count }
    $scope.Add($Name, $symbol);$script:ActiveContext.SlotCount = [int]($script:ActiveContext.SlotCount + $units);return $symbol
}
function Parse-Primary {
    $token = Get-CurrentToken
    if ($token.Kind -eq 'Integer') {
        Move-NextToken | Out-Null
        $unsigned = [UInt64]0
        $parsed = [UInt64]::TryParse([string]$token.Text, [System.Globalization.NumberStyles]::None, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$unsigned)
        if (-not $parsed) { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'Integer literal is outside the supported UInt64 range.' }
        if ($unsigned -le [UInt64][Int32]::MaxValue) { $literalType = 'Integer'; $literalValue = [Int64]$unsigned }
        elseif ($unsigned -le [UInt64][Int64]::MaxValue) { $literalType = 'Int64'; $literalValue = [Int64]$unsigned }
        else { $literalType = 'UInt64'; $literalValue = [UInt64]$unsigned }
        return (New-IntegerNode -Value $literalValue -Type $literalType -Line $token.Line -Column $token.Column)
    }
    if ($token.Kind -eq 'String') { Move-NextToken | Out-Null; return (New-StringNode -Value ([string]$token.Value) -Line $token.Line -Column $token.Column) }
    if ($token.Kind -eq 'Identifier' -and $token.Text -ceq 'null') { Move-NextToken | Out-Null; return (New-AstNode -Kind 'Null' -Type 'Null' -Value 0 -Line $token.Line -Column $token.Column) }
    if ($token.Kind -eq 'Identifier' -and ($token.Text -ceq 'true' -or $token.Text -ceq 'false')) {
        Move-NextToken | Out-Null
        return (New-BooleanNode -Value ([bool]($token.Text -ceq 'true')) -Line $token.Line -Column $token.Column)
    }
    if ($token.Kind -eq 'Identifier' -and $token.Text -ceq 'new') {
        Move-NextToken | Out-Null
        $typeToken = Get-CurrentToken
        if ($typeToken.Kind -ne 'Identifier') { Throw-SourceError -Line $typeToken.Line -Column $typeToken.Column -Message 'Expected Byte or Int64 after new.' }
        $elementType = Resolve-TypeName -Name ([string]$typeToken.Text) -Line $typeToken.Line -Column $typeToken.Column
        if ($elementType -notin @('UInt8','Int64')) { Throw-SourceError -Line $typeToken.Line -Column $typeToken.Column -Message 'Heap arrays support only Byte[] and Int64[] element types.' }
        Move-NextToken | Out-Null
        $null = Expect-Text -Text '[' -Description "'[' before array length"
        $lengthExpression = Parse-Expression
        if (-not (Test-NumericType -Type $lengthExpression.Type) -or (Get-PrimitiveTypeInfo -Type $lengthExpression.Type).Size -eq 8) {
            Throw-SourceError -Line $lengthExpression.Line -Column $lengthExpression.Column -Message 'Array length must be a 32-bit numeric expression.'
        }
        $null = Expect-Text -Text ']' -Description "']' after array length"
        return (New-AstNode -Kind 'NewArray' -Type ("Array<{0}>" -f $elementType) -Operand $lengthExpression -Line $token.Line -Column $token.Column)
    }
    if ($token.Kind -eq 'Identifier') {
        Move-NextToken | Out-Null
        $name = [string]$token.Text
        if($name -ceq 'sizeof' -or $name -ceq 'offsetof' -or $name -ceq 'offset_of'){
            $null=Expect-Text -Text '(' -Description "'(' after layout intrinsic";$tt=Get-CurrentToken;if($tt.Kind -ne 'Identifier'){Throw-SourceError -Line $tt.Line -Column $tt.Column -Message 'Expected a type name in layout intrinsic.'};$type=Resolve-TypeName -Name ([string]$tt.Text) -Line $tt.Line -Column $tt.Column;Move-NextToken|Out-Null
            if($name -ceq 'sizeof'){$null=Expect-Text -Text ')' -Description "')' after sizeof type";$info=Get-LanguageTypeInfo -Type $type;return (New-IntegerNode -Value ([Int64]$info.Size) -Type 'Integer' -Line $token.Line -Column $token.Column)}
            if(-not (Test-StructType -Type $type)){Throw-SourceError -Line $tt.Line -Column $tt.Column -Message 'offsetof requires a struct type.'};$null=Expect-Text -Text ',' -Description "',' before field name";$ft=Get-CurrentToken;$layout=$script:StructTypes[$type];if($ft.Kind -ne 'Identifier' -or -not $layout.Fields.ContainsKey([string]$ft.Text)){Throw-SourceError -Line $ft.Line -Column $ft.Column -Message ("Unknown field '{0}' on struct '{1}'." -f $ft.Text,$type)};$field=$layout.Fields[[string]$ft.Text];Move-NextToken|Out-Null;$null=Expect-Text -Text ')' -Description "')' after offsetof arguments";return (New-IntegerNode -Value ([Int64]$field.Offset) -Type 'Integer' -Line $token.Line -Column $token.Column)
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
            if ($name -ceq 'len') {
                if ($callArguments.Count -ne 1 -or ($callArguments[0].Type -ne 'String' -and -not (Test-ArrayType -Type $callArguments[0].Type) -and -not (Test-SliceType -Type $callArguments[0].Type))) {
                    Throw-SourceError -Line $token.Line -Column $token.Column -Message 'len expects exactly one String, Byte[], Int64[], or Slice<T> argument.'
                }
                return (New-AstNode -Kind 'Length' -Type 'Integer' -Operand $callArguments[0] -Line $token.Line -Column $token.Column)
            }
            if($name -ceq 'slice'){
                if($callArguments.Count -ne 3 -or (-not (Test-ArrayType -Type $callArguments[0].Type) -and -not (Test-SliceType -Type $callArguments[0].Type))){
                    Throw-SourceError -Line $token.Line -Column $token.Column -Message 'slice expects (Byte[]/Int64[]/Slice<T>, start, end).'
                }
                foreach($bound in @($callArguments[1],$callArguments[2])){
                    if(-not (Test-NumericType -Type $bound.Type) -or (Get-PrimitiveTypeInfo -Type $bound.Type).Size -eq 8){
                        Throw-SourceError -Line $bound.Line -Column $bound.Column -Message 'Slice start and end must be 32-bit integer expressions.'
                    }
                }
                $element=Get-DescriptorElementType -Type $callArguments[0].Type
                return (New-AstNode -Kind 'SliceRange' -Type ("Slice<{0}>" -f $element) -Left $callArguments[0] -Arguments @($callArguments[1],$callArguments[2]) -BorrowOrigin $callArguments[0].BorrowOrigin -BorrowOwner $(if(Test-ArrayType -Type $callArguments[0].Type){$callArguments[0].Symbol}else{$callArguments[0].BorrowOwner}) -Line $token.Line -Column $token.Column)
            }
            if ($name -ceq 'char_at') {
                if ($callArguments.Count -ne 2 -or $callArguments[0].Type -ne 'String' -or -not (Test-NumericType -Type $callArguments[1].Type) -or (Get-PrimitiveTypeInfo -Type $callArguments[1].Type).Size -eq 8) {
                    Throw-SourceError -Line $token.Line -Column $token.Column -Message 'char_at expects a String and a 32-bit integer index.'
                }
                return (New-AstNode -Kind 'Index' -Type 'UInt8' -Left $callArguments[0] -Right $callArguments[1] -Line $token.Line -Column $token.Column)
            }
            if ($name -ceq 'substring') {
                if ($callArguments.Count -ne 3 -or $callArguments[0].Type -ne 'String' -or -not (Test-NumericType -Type $callArguments[1].Type) -or -not (Test-NumericType -Type $callArguments[2].Type)) {
                    Throw-SourceError -Line $token.Line -Column $token.Column -Message 'substring expects (String, startIndex, length).'
                }
                return (New-AstNode -Kind 'Substring' -Type 'String' -Arguments ($callArguments.ToArray()) -Line $token.Line -Column $token.Column)
            }
            $target = $null
            $isBuiltin = $false
            if ($script:Functions.ContainsKey($name)) { $target = $script:Functions[$name] }
            elseif ($script:Builtins.ContainsKey($name)) { $target = $script:Builtins[$name]; $isBuiltin = $true }
            else { Throw-SourceError -Line $token.Line -Column $token.Column -Message ("Undefined function or standard-library intrinsic '{0}'." -f $name) }
            if ($isBuiltin) { $expectedParameters = @($target.ParameterTypes) }
            else { $expectedParameters = @($target.Parameters | ForEach-Object { [string]$_.Type }) }
            if ($callArguments.Count -ne $expectedParameters.Count) { Throw-SourceError -Line $token.Line -Column $token.Column -Message ("Function '{0}' expects {1} argument(s), but received {2}." -f $name, $expectedParameters.Count, $callArguments.Count) }
            for ($argIndex = 0; $argIndex -lt $callArguments.Count; $argIndex++) {
                $argumentInfo = Get-PrimitiveTypeInfo -Type $callArguments[$argIndex].Type
                if ($isBuiltin -and ($callArguments[$argIndex].Type -eq 'Boolean' -or ($null -ne $argumentInfo -and $argumentInfo.Size -eq 8))) {
                    Throw-SourceError -Line $callArguments[$argIndex].Line -Column $callArguments[$argIndex].Column -Message ("Argument type '{0}' is not supported at the native Win64 ABI boundary for '{1}'." -f $callArguments[$argIndex].Type, $name)
                }
                if($callArguments[$argIndex].Type -eq 'Null' -and (Test-PointerType -Type $expectedParameters[$argIndex])){$callArguments[$argIndex].Type=$expectedParameters[$argIndex]}
                if($isBuiltin -and (Test-StructType -Type $callArguments[$argIndex].Type)){Throw-SourceError -Line $callArguments[$argIndex].Line -Column $callArguments[$argIndex].Column -Message ("Struct type '{0}' cannot cross the external/native Win64 ABI boundary for '{1}' by value." -f $callArguments[$argIndex].Type,$name)}
                if(-not $isBuiltin -and (Test-StructType -Type $callArguments[$argIndex].Type) -and -not (Test-StructLValue -Node $callArguments[$argIndex])){Throw-SourceError -Line $callArguments[$argIndex].Line -Column $callArguments[$argIndex].Column -Message 'Internal function struct arguments must be addressable struct variables or fields.'}
                if($isBuiltin -and ((Test-PointerType -Type $callArguments[$argIndex].Type) -or (Test-DescriptorType -Type $callArguments[$argIndex].Type))){Throw-SourceError -Line $callArguments[$argIndex].Line -Column $callArguments[$argIndex].Column -Message 'Typed pointers and slices are not accepted by the fixed native Win64 builtin ABI.'}
                if(-not $isBuiltin -and (Test-DescriptorType -Type $callArguments[$argIndex].Type) -and $callArguments[$argIndex].Kind -ne 'Variable'){Throw-SourceError -Line $callArguments[$argIndex].Line -Column $callArguments[$argIndex].Column -Message 'Array and Slice arguments must be named descriptor variables for internal calls.'}
                if(-not $isBuiltin -and (Test-ArrayType -Type $expectedParameters[$argIndex])){
                    $owner=$callArguments[$argIndex].Symbol
                    if($null -eq $owner -or -not [bool]$owner.OwnedBuffer){Throw-SourceError -Line $callArguments[$argIndex].Line -Column $callArguments[$argIndex].Column -Message 'Array arguments transfer ownership and require a named owned heap buffer.'}
                    Assert-OwnerNotBorrowed -Symbol $owner -Line $callArguments[$argIndex].Line -Column $callArguments[$argIndex].Column
                    $owner.Moved=$true
                }
                if ($callArguments[$argIndex].Type -ne $expectedParameters[$argIndex]) { Throw-SourceError -Line $callArguments[$argIndex].Line -Column $callArguments[$argIndex].Column -Message ("Argument {0} of '{1}' must be {2}, not {3}." -f ($argIndex + 1), $name, $expectedParameters[$argIndex], $callArguments[$argIndex].Type) }
            }
            $builtinName = ''
            $returnType = 'Integer'
            if ($isBuiltin) { $builtinName = [string]$target.Builtin; $returnType = [string]$target.ReturnType }
            else { $returnType = [string]$target.ReturnType }
            if ($isBuiltin -and $returnType -eq 'Boolean') { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'Boolean return values are not supported at the native Win64 import ABI boundary.' }
            return (New-AstNode -Kind 'Call' -Type $returnType -Name $name -Builtin $builtinName -Arguments ($callArguments.ToArray()) -Line $token.Line -Column $token.Column)
        }
        if((Test-StructType -Type $name) -and (Test-CurrentText '{')){return (Parse-StructLiteral -TypeName $name -TypeToken $token)}
        $symbol = Find-Variable -Name $name
        if ($null -eq $symbol) { Throw-SourceError -Line $token.Line -Column $token.Column -Message ("Undefined variable '{0}'." -f $name) }
        Assert-VariableUsable -Symbol $symbol -Line $token.Line -Column $token.Column
        $v=New-AstNode -Kind 'Variable' -Type $symbol.Type -Name $name -Slot $symbol.Slot -ByReference ([bool]$symbol.ByReference) -BorrowOrigin $symbol.BorrowOrigin -BorrowOwner $symbol.BorrowOwner -Symbol $symbol -Line $token.Line -Column $token.Column
        if(Test-CurrentText '.'){return (Parse-StructFieldSuffix -BaseNode $v)}
        return $v
    }
    if ($token.Text -ceq '(') { Move-NextToken | Out-Null; $value = Parse-Expression; $null = Expect-Text -Text ')' -Description "')'"; return $value }
    Throw-SourceError -Line $token.Line -Column $token.Column -Message ("Expected an integer, string, variable, function call, or parenthesized expression; found '{0}'." -f $token.Text)
}
function Parse-Unary {
    $token = Get-CurrentToken
    if ($token.Text -ceq '&') {
        $operator=Move-NextToken;$target=Parse-Unary
        if($target.Kind -notin @('Variable','StructField','Index','Dereference')){Throw-SourceError -Line $operator.Line -Column $operator.Column -Message 'Address-of requires an addressable local variable, struct field, or indexed heap-array element; rvalues and temporaries cannot be addressed.'}
        if((Test-DescriptorType -Type $target.Type) -or $target.Type -eq 'String' -or $target.Type -eq 'Null'){Throw-SourceError -Line $operator.Line -Column $operator.Column -Message 'Address-of requires a concrete scalar or struct lvalue.'}
        $borrow=Get-ExpressionBorrowInfo -Node $target
        return (New-AstNode -Kind 'AddressOf' -Type ("Ptr<{0}>" -f $target.Type) -Operand $target -BorrowOrigin $borrow.Origin -BorrowOwner $borrow.Owner -Line $operator.Line -Column $operator.Column)
    }
    if ($token.Text -ceq '*') {
        $operator=Move-NextToken;$pointer=Parse-Unary
        if(-not (Test-PointerType -Type $pointer.Type)){Throw-SourceError -Line $operator.Line -Column $operator.Column -Message ("Pointer dereference requires Ptr<T>; received {0}." -f $pointer.Type)}
        $borrow=Get-ExpressionBorrowInfo -Node $pointer
        return (New-AstNode -Kind 'Dereference' -Type (Get-PointerElementType -Type $pointer.Type) -Operand $pointer -BorrowOrigin $borrow.Origin -BorrowOwner $borrow.Owner -Line $operator.Line -Column $operator.Column)
    }
    if ($token.Text -ceq '!') {
        $operator = Move-NextToken
        $operand = Parse-Unary
        if ($operand.Type -ne 'Boolean') { Throw-SourceError -Line $operator.Line -Column $operator.Column -Message 'Logical NOT requires a Boolean operand.' }
        return (New-AstNode -Kind 'Not' -Type 'Boolean' -Operator '!' -Operand $operand -Line $operator.Line -Column $operator.Column)
    }
    if ($token.Text -ceq '+' -or $token.Text -ceq '-') {
        $operator = Move-NextToken; $next = Get-CurrentToken
        if ($operator.Text -ceq '-' -and $next.Kind -eq 'Integer' -and $next.Text -ceq '2147483648') { Move-NextToken | Out-Null; return (New-IntegerNode -Value ([long]([int]::MinValue)) -Line $operator.Line -Column $operator.Column) }
        if ($operator.Text -ceq '-' -and $next.Kind -eq 'Integer' -and $next.Text -ceq '9223372036854775808') { Move-NextToken | Out-Null; return (New-IntegerNode -Value ([Int64]::MinValue) -Type 'Int64' -Line $operator.Line -Column $operator.Column) }
        $operand = Parse-Unary
        if (-not (Test-NumericType -Type $operand.Type)) { Throw-SourceError -Line $operator.Line -Column $operator.Column -Message ("Unary operator '{0}' requires a numeric primitive operand." -f $operator.Text) }
        return (New-AstNode -Kind 'Unary' -Type $operand.Type -Operator ([string]$operator.Text) -Operand $operand -Line $operator.Line -Column $operator.Column)
    }
    $value = Parse-Primary
    while ($true) {
        if (Test-CurrentText '[') {
            $openIndex = Move-NextToken
            $indexExpression = Parse-Expression
            if(-not (Test-NumericType -Type $indexExpression.Type) -or (Get-PrimitiveTypeInfo -Type $indexExpression.Type).Size -eq 8){
                Throw-SourceError -Line $indexExpression.Line -Column $indexExpression.Column -Message 'Collection indices and slice bounds must be 32-bit integer expressions.'
            }
            if(Test-CurrentText '..'){
                if(-not (Test-ArrayType -Type $value.Type) -and -not (Test-SliceType -Type $value.Type)){Throw-SourceError -Line $openIndex.Line -Column $openIndex.Column -Message 'Range slicing requires a Byte[], Int64[], or Slice<T> descriptor.'}
                Move-NextToken|Out-Null;$endExpression=Parse-Expression;$null=Expect-Text -Text ']' -Description "']' after slice range"
                if(-not (Test-NumericType -Type $endExpression.Type) -or (Get-PrimitiveTypeInfo -Type $endExpression.Type).Size -eq 8){Throw-SourceError -Line $endExpression.Line -Column $endExpression.Column -Message 'Slice start and end must be 32-bit integer expressions.'}
                $element=Get-DescriptorElementType -Type $value.Type;$borrow=Get-ExpressionBorrowInfo -Node $value
                if(Test-ArrayType -Type $value.Type){$borrow.Owner=$value.Symbol}
                $value=New-AstNode -Kind 'SliceRange' -Type ("Slice<{0}>" -f $element) -Left $value -Arguments @($indexExpression,$endExpression) -BorrowOrigin $borrow.Origin -BorrowOwner $borrow.Owner -Line $openIndex.Line -Column $openIndex.Column
                continue
            }
            $null = Expect-Text -Text ']' -Description "']' after collection index"
            if ($value.Type -eq 'String') { $elementType = 'UInt8' }
            elseif (Test-DescriptorType -Type $value.Type) { $elementType = Get-DescriptorElementType -Type $value.Type }
            else { Throw-SourceError -Line $openIndex.Line -Column $openIndex.Column -Message 'Indexing requires a String, Byte[], Int64[], or Slice<T> value.' }
            $borrow=Get-ExpressionBorrowInfo -Node $value
            $value = New-AstNode -Kind 'Index' -Type $elementType -Left $value -Right $indexExpression -BorrowOrigin $borrow.Origin -BorrowOwner $borrow.Owner -Line $openIndex.Line -Column $openIndex.Column
            continue
        }
        if(Test-CurrentText '.'){
            if(-not (Test-StructType -Type $value.Type)){ $dot=Get-CurrentToken;Throw-SourceError -Line $dot.Line -Column $dot.Column -Message ("Type '{0}' has no fields." -f $value.Type) }
            $value=Parse-StructFieldSuffix -BaseNode $value
            continue
        }
        if(Test-CurrentText '->'){
            $arrow=Move-NextToken
            if(-not (Test-PointerType -Type $value.Type)){Throw-SourceError -Line $arrow.Line -Column $arrow.Column -Message 'The -> operator requires a typed Ptr<T> value.'}
            $borrow=Get-ExpressionBorrowInfo -Node $value
            $deref=New-AstNode -Kind 'Dereference' -Type (Get-PointerElementType -Type $value.Type) -Operand $value -BorrowOrigin $borrow.Origin -BorrowOwner $borrow.Owner -Line $arrow.Line -Column $arrow.Column
            if(-not (Test-StructType -Type $deref.Type)){Throw-SourceError -Line $arrow.Line -Column $arrow.Column -Message 'The -> operator requires Ptr<Struct>.'}
            $value=Parse-StructFieldSuffix -BaseNode $deref -FirstDotConsumed $true
            continue
        }
        if (-not (Test-CurrentText 'as')) { break }
        $operator = Move-NextToken
        $truncate = $false
        if ((Get-CurrentToken).Text -ceq 'trunc') { Move-NextToken | Out-Null; $truncate = $true }
        $typeToken = Get-CurrentToken
        if ($typeToken.Kind -ne 'Identifier') { Throw-SourceError -Line $typeToken.Line -Column $typeToken.Column -Message "Expected a primitive type after 'as'." }
        Move-NextToken | Out-Null
        $targetType = Resolve-TypeName -Name ([string]$typeToken.Text) -Line $typeToken.Line -Column $typeToken.Column
        if (-not (Test-NumericType -Type $value.Type) -or -not (Test-NumericType -Type $targetType)) {
            Throw-SourceError -Line $operator.Line -Column $operator.Column -Message "'as' casts require numeric primitive source and target types."
        }
        $value = New-AstNode -Kind 'Cast' -Type $targetType -Operand $value -Value ([bool]$truncate) -Line $operator.Line -Column $operator.Column
    }
    return $value
}
function Parse-Term {
    $value = Parse-Unary
    while ((Test-CurrentText '*') -or (Test-CurrentText '/')) {
        $operator = Move-NextToken; $right = Parse-Unary
        if ($operator.Text -eq '+' -and $value.Type -eq 'String' -and $right.Type -eq 'String') {
            $value = New-AstNode -Kind 'Concat' -Type 'String' -Left $value -Right $right -Line $operator.Line -Column $operator.Column
        } else {
            if ($value.Type -ne $right.Type -or -not (Test-NumericType -Type $value.Type)) { Throw-SourceError -Line $operator.Line -Column $operator.Column -Message ("Operator '{0}' requires matching numeric primitive operands or two Strings for concatenation." -f $operator.Text) }
            $value = New-AstNode -Kind 'Binary' -Type $value.Type -Operator ([string]$operator.Text) -Left $value -Right $right -Line $operator.Line -Column $operator.Column
        }
    }
    return $value
}
function Parse-AdditiveExpression {
    $value = Parse-Term
    while ((Test-CurrentText '+') -or (Test-CurrentText '-')) {
        $operator = Move-NextToken; $right = Parse-Term
        if ($operator.Text -ceq '+' -and $value.Type -eq 'String' -and $right.Type -eq 'String') {
            $value = New-AstNode -Kind 'Concat' -Type 'String' -Left $value -Right $right -Line $operator.Line -Column $operator.Column
        } else {
            if ($value.Type -ne $right.Type -or -not (Test-NumericType -Type $value.Type)) { Throw-SourceError -Line $operator.Line -Column $operator.Column -Message ("Operator '{0}' requires matching numeric primitive operands or two Strings for concatenation." -f $operator.Text) }
            $value = New-AstNode -Kind 'Binary' -Type $value.Type -Operator ([string]$operator.Text) -Left $value -Right $right -Line $operator.Line -Column $operator.Column
        }
    }
    return $value
}
function Parse-ComparisonExpression {
    $left = Parse-AdditiveExpression
    $operatorToken = Get-CurrentToken
    $comparisonOperators = @('<', '>', '<=', '>=', '==', '!=')
    if ($comparisonOperators -notcontains $operatorToken.Text) { return $left }
    $operator = Move-NextToken
    $right = Parse-AdditiveExpression
    if ($left.Type -ne $right.Type -or (-not (Test-NumericType -Type $left.Type) -and $left.Type -ne 'Boolean')) {
        Throw-SourceError -Line $operator.Line -Column $operator.Column -Message ("Comparison '{0}' requires matching Integer or Boolean operands." -f $operator.Text)
    }
    if ($left.Type -eq 'Boolean' -and @('==', '!=') -notcontains $operator.Text) {
        Throw-SourceError -Line $operator.Line -Column $operator.Column -Message 'Boolean values support only == and != comparisons.'
    }
    $next = Get-CurrentToken
    if ($comparisonOperators -contains $next.Text) {
        Throw-SourceError -Line $next.Line -Column $next.Column -Message 'Chained comparisons are not supported; use a nested condition.'
    }
    return (New-AstNode -Kind 'Comparison' -Type 'Boolean' -Operator ([string]$operator.Text) -Left $left -Right $right -Line $operator.Line -Column $operator.Column)
}
function Parse-LogicalAndExpression {
    $value = Parse-ComparisonExpression
    while (Test-CurrentText '&&') {
        $operator = Move-NextToken; $right = Parse-ComparisonExpression
        if ($value.Type -ne 'Boolean' -or $right.Type -ne 'Boolean') { Throw-SourceError -Line $operator.Line -Column $operator.Column -Message 'Logical AND requires Boolean operands.' }
        $value = New-AstNode -Kind 'Logical' -Type 'Boolean' -Operator '&&' -Left $value -Right $right -Line $operator.Line -Column $operator.Column
    }
    return $value
}
function Parse-LogicalOrExpression {
    $value = Parse-LogicalAndExpression
    while (Test-CurrentText '||') {
        $operator = Move-NextToken; $right = Parse-LogicalAndExpression
        if ($value.Type -ne 'Boolean' -or $right.Type -ne 'Boolean') { Throw-SourceError -Line $operator.Line -Column $operator.Column -Message 'Logical OR requires Boolean operands.' }
        $value = New-AstNode -Kind 'Logical' -Type 'Boolean' -Operator '||' -Left $value -Right $right -Line $operator.Line -Column $operator.Column
    }
    return $value
}
function Parse-Expression { return (Parse-LogicalOrExpression) }
function Get-ConstantValue {
    param([object] $Node)
    if ($Node.Kind -eq 'Integer') { return [pscustomobject]@{ Known = $true; Type = [string]$Node.Type; Value = $Node.Value } }
    if ($Node.Kind -eq 'Boolean') { return [pscustomobject]@{ Known = $true; Type = 'Boolean'; Value = [bool]$Node.Value } }
    if ($Node.Kind -eq 'String') { return [pscustomobject]@{ Known = $true; Type = 'String'; Value = [string]$Node.Value } }
    if ($Node.Kind -eq 'Cast') {
        $child = Get-ConstantValue -Node $Node.Operand
        if (-not $child.Known) { return [pscustomobject]@{ Known=$false; Type=$Node.Type; Value=$null } }
        $converted = Convert-ConstantToPrimitive -Value $child.Value -TargetType $Node.Type -Truncate ([bool]$Node.Value) -Line $Node.Line -Column $Node.Column
        return [pscustomobject]@{ Known=$true; Type=$Node.Type; Value=$converted }
    }
    if ($Node.Kind -eq 'Variable' -or $Node.Kind -eq 'Call') { return [pscustomobject]@{ Known = $false; Type = $Node.Type; Value = $null } }
    if ($Node.Kind -eq 'Not') {
        $child = Get-ConstantValue -Node $Node.Operand
        if (-not $child.Known) { return [pscustomobject]@{ Known = $false; Type = 'Boolean'; Value = $null } }
        return [pscustomobject]@{ Known = $true; Type = 'Boolean'; Value = (-not [bool]$child.Value) }
    }
    if ($Node.Kind -eq 'Logical') {
        $left = Get-ConstantValue -Node $Node.Left
        if (-not $left.Known) { return [pscustomobject]@{ Known = $false; Type = 'Boolean'; Value = $null } }
        $leftBool = [bool]$left.Value
        if ($Node.Operator -eq '&&' -and -not $leftBool) { return [pscustomobject]@{ Known = $true; Type = 'Boolean'; Value = $false } }
        if ($Node.Operator -eq '||' -and $leftBool) { return [pscustomobject]@{ Known = $true; Type = 'Boolean'; Value = $true } }
        $right = Get-ConstantValue -Node $Node.Right
        if (-not $right.Known) { return [pscustomobject]@{ Known = $false; Type = 'Boolean'; Value = $null } }
        if ($Node.Operator -eq '&&') { $result = ($leftBool -and [bool]$right.Value) } else { $result = ($leftBool -or [bool]$right.Value) }
        return [pscustomobject]@{ Known = $true; Type = 'Boolean'; Value = [bool]$result }
    }
    if ($Node.Kind -eq 'Unary') {
        $child = Get-ConstantValue -Node $Node.Operand
        if (-not $child.Known) { return [pscustomobject]@{ Known = $false; Type = 'Integer'; Value = $null } }
        $number = [System.Numerics.BigInteger]::Parse([string]$child.Value, [System.Globalization.CultureInfo]::InvariantCulture); if ($Node.Operator -eq '-') { $number = -$number }
        if ($Node.Type -eq 'Integer') {
            if ($number -lt [int]::MinValue -or $number -gt [int]::MaxValue) { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Integer result is outside the supported signed 32-bit range.' }
            return [pscustomobject]@{ Known = $true; Type = 'Integer'; Value = [Int64]$number }
        }
        $converted = Convert-ConstantToPrimitive -Value $number -TargetType $Node.Type -Truncate $true -Line $Node.Line -Column $Node.Column
        return [pscustomobject]@{ Known = $true; Type = $Node.Type; Value = $converted }
    }
    if ($Node.Kind -eq 'Comparison') {
        $left = Get-ConstantValue -Node $Node.Left
        $right = Get-ConstantValue -Node $Node.Right
        if (-not $left.Known -or -not $right.Known) { return [pscustomobject]@{ Known = $false; Type = 'Boolean'; Value = $null } }
        if ($Node.Left.Type -eq 'Boolean') { $a = [bool]$left.Value; $b = [bool]$right.Value } else { $a = [System.Numerics.BigInteger]::Parse([string]$left.Value, [System.Globalization.CultureInfo]::InvariantCulture); $b = [System.Numerics.BigInteger]::Parse([string]$right.Value, [System.Globalization.CultureInfo]::InvariantCulture) }
        switch ($Node.Operator) {
            '<'  { $result = ($a -lt $b) }
            '>'  { $result = ($a -gt $b) }
            '<=' { $result = ($a -le $b) }
            '>=' { $result = ($a -ge $b) }
            '==' { $result = ($a -eq $b) }
            '!=' { $result = ($a -ne $b) }
            default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Unsupported comparison operator '{0}'." -f $Node.Operator) }
        }
        return [pscustomobject]@{ Known = $true; Type = 'Boolean'; Value = [bool]$result }
    }
    if ($Node.Kind -eq 'Binary') {
        $left = Get-ConstantValue -Node $Node.Left; $right = Get-ConstantValue -Node $Node.Right
        if (-not $left.Known -or -not $right.Known) { return [pscustomobject]@{ Known = $false; Type = 'Integer'; Value = $null } }
        $a = [System.Numerics.BigInteger]::Parse([string]$left.Value, [System.Globalization.CultureInfo]::InvariantCulture); $b = [System.Numerics.BigInteger]::Parse([string]$right.Value, [System.Globalization.CultureInfo]::InvariantCulture)
        switch ($Node.Operator) {
            '+' { $number = $a + $b }
            '-' { $number = $a - $b }
            '*' { $number = $a * $b }
            '/' { if ($b -eq 0) { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Division by zero is not allowed.' }; $number = [long][Math]::Truncate(([double]$a / [double]$b)) }
            default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Unsupported operator '{0}'." -f $Node.Operator) }
        }
        if ($Node.Type -eq 'Integer') {
            if ($number -lt [int]::MinValue -or $number -gt [int]::MaxValue) { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Integer result is outside the supported signed 32-bit range.' }
            return [pscustomobject]@{ Known = $true; Type = 'Integer'; Value = [Int64]$number }
        }
        $converted = Convert-ConstantToPrimitive -Value $number -TargetType $Node.Type -Truncate $true -Line $Node.Line -Column $Node.Column
        return [pscustomobject]@{ Known = $true; Type = $Node.Type; Value = $converted }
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
        if ($depth -eq 0 -and $token.Kind -eq 'Identifier' -and $token.Text -ceq 'fn') {
            $functionStart = $i; $fnToken = $token; $i++
            if ($i -ge $tokens.Length -or $tokens[$i].Kind -ne 'Identifier') { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $fnToken.Line -Column $fnToken.Column -Message 'Expected a function name after fn.' }
            $nameToken = $tokens[$i]; $name = [string]$nameToken.Text; $i++
            if (@('print', 'let', 'fn', 'return', 'import', 'if', 'else', 'while', 'true', 'false', 'break', 'continue') -contains $name) { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message 'Reserved keyword cannot be used as a function name.' }
            if ($i -ge $tokens.Length -or $tokens[$i].Text -cne '(') { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message "Expected '(' after function name." }; $i++
            $params = [System.Collections.Generic.List[object]]::new(); $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
            if ($i -lt $tokens.Length -and $tokens[$i].Text -cne ')') {
                while ($true) {
                    if ($i -ge $tokens.Length -or $tokens[$i].Kind -ne 'Identifier') { $script:SourceDisplay = $Module.Path; $cur = $tokens[[Math]::Min($i, $tokens.Length - 1)]; Throw-SourceError -Line $cur.Line -Column $cur.Column -Message 'Expected a parameter name.' }
                    $paramToken = $tokens[$i]
                    if (@('print', 'let', 'fn', 'return', 'import', 'if', 'else', 'while', 'true', 'false', 'break', 'continue') -contains $paramToken.Text) { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $paramToken.Line -Column $paramToken.Column -Message 'Reserved keyword cannot be used as a parameter name.' }
                    if (-not $seen.Add([string]$paramToken.Text)) { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $paramToken.Line -Column $paramToken.Column -Message ("Duplicate parameter '{0}'." -f $paramToken.Text) }
                    $i++
                    $parameterType = 'Integer'
                    if ($i -lt $tokens.Length -and $tokens[$i].Text -ceq ':') {
                        $i++
                        if ($i -ge $tokens.Length -or $tokens[$i].Kind -ne 'Identifier') { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $paramToken.Line -Column $paramToken.Column -Message 'Expected a primitive parameter type after :.' }
                        $script:SourceDisplay = $Module.Path
                        $typeInfo = Resolve-TypeFromTokenArray -Tokens $tokens -Index $i -Path $Module.Path
                        $parameterType = [string]$typeInfo.Type
                        if ($parameterType -eq 'String') { Throw-SourceError -Line $tokens[$i].Line -Column $tokens[$i].Column -Message 'String function parameters are not yet supported by the generated Win64 function ABI.' }
                        $i = [int]$typeInfo.NextIndex
                    }
                    $params.Add([pscustomobject]@{ Text=[string]$paramToken.Text; Type=$parameterType; Line=[int]$paramToken.Line; Column=[int]$paramToken.Column })
                    if ($i -lt $tokens.Length -and $tokens[$i].Text -ceq ',') { $i++; continue }; break
                }
            }
            if ($i -ge $tokens.Length -or $tokens[$i].Text -cne ')') { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message "Expected ')' after function parameters." }; $i++
            $functionReturnType = 'Integer'
            if ($i -lt $tokens.Length -and $tokens[$i].Text -ceq ':') {
                $i++
                if ($i -ge $tokens.Length -or $tokens[$i].Kind -ne 'Identifier') { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message 'Expected a primitive return type after :.' }
                $script:SourceDisplay = $Module.Path
                $returnInfo = Resolve-TypeFromTokenArray -Tokens $tokens -Index $i -Path $Module.Path
                $functionReturnType = [string]$returnInfo.Type
                if ($functionReturnType -eq 'String') { Throw-SourceError -Line $tokens[$i].Line -Column $tokens[$i].Column -Message 'String function returns are not yet supported by the generated Win64 function ABI.' }
                $i = [int]$returnInfo.NextIndex
            }
            $legacyBaselineMode = [string]::Equals([Environment]::GetEnvironmentVariable('SHARNOU_BASELINE_M1_M6'), '1', [StringComparison]::Ordinal)
            $returnShift=if((Test-StructType -Type $functionReturnType) -or (Test-SliceType -Type $functionReturnType)){1}else{0}
            if (($params.Count+$returnShift) -gt 16 -or ($legacyBaselineMode -and $params.Count -gt 4)) {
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
            $functionObject = [pscustomobject]@{ Name = $name; ModulePath = $Module.Path; Module = $Module; HeaderIndex = [int]$functionStart; BodyOpenIndex = $bodyOpen; BodyCloseIndex = $bodyClose; Parameters = $params.ToArray(); ReturnType = $functionReturnType; Label = ("__sharnou_fn_{0}_{1}" -f $index, $name); Context = $null; BodyStatements = @(); ReturnExpression = $null; Index = $index }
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
    if($token.Text -ceq '*' -or $token.Text -ceq '('){
        $target=Parse-Unary
        if(-not (Test-CurrentText '=')){$next=Get-CurrentToken;Throw-SourceError -Line $next.Line -Column $next.Column -Message 'Expected = after pointer or field lvalue.'}
        Move-NextToken|Out-Null;$value=Parse-Expression;Validate-ConstantArithmetic -Node $value;$null=Expect-Text -Text ';' -Description "';' after lvalue assignment"
        if($target.Type -ne $value.Type){Throw-SourceError -Line $value.Line -Column $value.Column -Message ("Lvalue assignment type mismatch: target is {0}, value is {1}." -f $target.Type,$value.Type)}
        if((Test-StructType -Type $target.Type) -and -not (Test-StructLValue -Node $value) -and $value.Kind -ne 'StructLiteral' -and -not ($value.Kind -eq 'Call' -and (Test-StructType -Type $value.Type))){Throw-SourceError -Line $value.Line -Column $value.Column -Message 'Struct lvalue assignment requires a struct variable, literal or struct-returning function.'}
        return (New-Statement -Kind 'LValueAssign' -Target $target -Type $target.Type -Expression $value -Line $target.Line -Column $target.Column)
    }
    if ($token.Kind -ne 'Identifier') { Throw-SourceError -Line $token.Line -Column $token.Column -Message ("Expected a statement; found '{0}'." -f $token.Text) }
    if ($token.Text -ceq 'import' -or $token.Text -ceq 'fn') { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'Imports and function definitions are only valid at module scope.' }
    if ($token.Text -ceq 'if') {
        Move-NextToken | Out-Null
        $null = Expect-Text -Text '(' -Description "'(' after if"
        $condition = Parse-Expression
        if (-not (Test-NumericType -Type $condition.Type) -and $condition.Type -ne 'Boolean') { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'if condition must be a numeric primitive or Boolean expression.' }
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
        if (-not (Test-NumericType -Type $condition.Type) -and $condition.Type -ne 'Boolean') { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'while condition must be a numeric primitive or Boolean expression.' }
        Validate-ConstantArithmetic -Node $condition
        $null = Expect-Text -Text ')' -Description "')' after while condition"
        $script:LoopDepth++
        try { $body = Parse-BlockStatement } finally { $script:LoopDepth-- }
        return (New-Statement -Kind 'While' -Expression $condition -Statements @($body.Statements) -Line $token.Line -Column $token.Column)
    }
    if ($token.Text -ceq 'break' -or $token.Text -ceq 'continue') {
        if ($script:LoopDepth -le 0) { Throw-SourceError -Line $token.Line -Column $token.Column -Message ("'{0}' is only valid inside a while loop." -f $token.Text) }
        Move-NextToken | Out-Null
        $null = Expect-Text -Text ';' -Description ("';' after {0}" -f $token.Text)
        if ($token.Text -ceq 'break') { return (New-Statement -Kind 'Break' -Line $token.Line -Column $token.Column) }
        return (New-Statement -Kind 'Continue' -Line $token.Line -Column $token.Column)
    }
    if ($token.Text -ceq 'print') {
        Move-NextToken | Out-Null; $null = Expect-Text -Text '(' -Description "'(' after print"; $expression = Parse-Expression; Validate-ConstantArithmetic -Node $expression; $null = Expect-Text -Text ')' -Description "')' after print expression"; $null = Expect-Text -Text ';' -Description "';' after print statement"
        if(Test-StructType -Type $expression.Type){Throw-SourceError -Line $expression.Line -Column $expression.Column -Message 'Struct values cannot be printed directly; print a primitive field instead.'}
        if((Test-PointerType -Type $expression.Type) -or (Test-DescriptorType -Type $expression.Type)){Throw-SourceError -Line $expression.Line -Column $expression.Column -Message 'Pointer, array and slice descriptors cannot be printed directly; print a primitive value or len(descriptor).'}
        return (New-Statement -Kind 'Print' -Expression $expression -Line $token.Line -Column $token.Column)
    }
    if ($token.Text -ceq 'let') {
        Move-NextToken | Out-Null; $nameToken = Get-CurrentToken
        if ($nameToken.Kind -ne 'Identifier' -or @('print', 'let', 'fn', 'return', 'import', 'if', 'else', 'while', 'true', 'false', 'break', 'continue','struct') -contains $nameToken.Text) { Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message "Expected a variable name after 'let'." }
        Move-NextToken | Out-Null; $name = [string]$nameToken.Text
        $declaredType = $null
        if (Test-CurrentText ':') {
            Move-NextToken | Out-Null
            $typeToken = Get-CurrentToken
            if ($typeToken.Kind -ne 'Identifier') { Throw-SourceError -Line $typeToken.Line -Column $typeToken.Column -Message 'Expected a primitive type after :.' }
            $declaredType = Resolve-DeclaredTypeFromCurrent
        }
        $null = Expect-Text -Text '=' -Description "'=' in variable declaration"
        $expression = Parse-Expression; Validate-ConstantArithmetic -Node $expression; $null = Expect-Text -Text ';' -Description "';' after variable declaration"
        if ($null -eq $declaredType) {
            if($expression.Type -eq 'Null'){Throw-SourceError -Line $expression.Line -Column $expression.Column -Message 'A null pointer literal requires an explicit Ptr<T> destination type.'}
            $declaredType = [string]$expression.Type
        }
        if($expression.Type -eq 'Null' -and (Test-PointerType -Type $declaredType)){$expression.Type=$declaredType}
        if ($expression.Type -ne $declaredType) {
            if ((Test-NumericType -Type $expression.Type) -and (Test-NumericType -Type $declaredType)) {
                $constant = Get-ConstantValue -Node $expression
                if (-not $constant.Known) { Throw-SourceError -Line $expression.Line -Column $expression.Column -Message ("Initializer type {0} does not match explicitly declared {1}; use 'as' or 'as trunc' for conversion." -f $expression.Type, $declaredType) }
                $null = Convert-ConstantToPrimitive -Value $constant.Value -TargetType $declaredType -Truncate $false -Line $expression.Line -Column $expression.Column
                $expression = New-AstNode -Kind 'Cast' -Type $declaredType -Operand $expression -Value $false -Line $expression.Line -Column $expression.Column
            } else {
                if((Test-PointerType -Type $declaredType) -and (Test-PointerType -Type $expression.Type)){Throw-SourceError -Line $expression.Line -Column $expression.Column -Message ("Pointer type mismatch: expected {0}, received {1}." -f $declaredType,$expression.Type)}
                Throw-SourceError -Line $expression.Line -Column $expression.Column -Message ("Initializer type {0} does not match explicitly declared {1}." -f $expression.Type, $declaredType)
            }
        }
        $symbol = Declare-Variable -Name $name -Type $declaredType -Line $nameToken.Line -Column $nameToken.Column
        if(Test-ArrayType -Type $declaredType){
            if($expression.Kind -eq 'NewArray'){$symbol.OwnedBuffer=$true}
            elseif($expression.Kind -eq 'Variable' -and (Test-ArrayType -Type $expression.Type)){
                Assert-VariableUsable -Symbol $expression.Symbol -Line $expression.Line -Column $expression.Column
                Assert-OwnerNotBorrowed -Symbol $expression.Symbol -Line $expression.Line -Column $expression.Column
                $expression.Symbol.Moved=$true;$symbol.OwnedBuffer=$true
            }else{Throw-SourceError -Line $expression.Line -Column $expression.Column -Message 'Owned Byte[]/Int64[] bindings require a fresh heap allocation or an explicit move from another owned binding.'}
        }
        if((Test-PointerType -Type $declaredType) -or (Test-SliceType -Type $declaredType)){
            $borrow=Get-ExpressionBorrowInfo -Node $expression
            Assert-BorrowScope -BorrowInfo $borrow -DestinationScopeDepth ([int]$symbol.ScopeDepth) -Line $expression.Line -Column $expression.Column
            $symbol.BorrowOrigin=$borrow.Origin;$symbol.BorrowOwner=$borrow.Owner
            Register-BorrowBinding -BorrowSymbol $symbol
        }
        return (New-Statement -Kind 'Let' -Name $name -Type $symbol.Type -Slot $symbol.Slot -Expression $expression -Line $nameToken.Line -Column $nameToken.Column)
    }
    if ($token.Text -ceq 'return') {
        if ($null -eq $script:CurrentFunction) { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'return is only valid inside a function.' }
        if ([string]::Equals([Environment]::GetEnvironmentVariable('SHARNOU_BASELINE_M1_M6'), '1', [StringComparison]::Ordinal) -and $script:BlockDepth -ne 0) { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'return must appear at the top level of a function body in the current language subset.' }
        Move-NextToken | Out-Null; $expression = Parse-Expression; Validate-ConstantArithmetic -Node $expression
        if($expression.Type -eq 'Null' -and (Test-PointerType -Type $script:CurrentFunction.ReturnType)){$expression.Type=$script:CurrentFunction.ReturnType}
        if ($expression.Type -ne $script:CurrentFunction.ReturnType) { Throw-SourceError -Line $expression.Line -Column $expression.Column -Message ("Function '{0}' returns {1}, but this return expression has type {2}." -f $script:CurrentFunction.Name, $script:CurrentFunction.ReturnType, $expression.Type) }
        if((Test-StructType -Type $expression.Type) -and -not (Test-StructLValue -Node $expression)){Throw-SourceError -Line $expression.Line -Column $expression.Column -Message 'Struct return requires an addressable local or parameter; returning a temporary struct is unsupported.'}
        if((Test-PointerType -Type $expression.Type) -or (Test-SliceType -Type $expression.Type)){
            $borrow=Get-ExpressionBorrowInfo -Node $expression
            Assert-BorrowScope -BorrowInfo $borrow -DestinationScopeDepth 0 -Line $expression.Line -Column $expression.Column -Returning $true
            if($null -ne $borrow.Owner){
                if([int]$borrow.Owner.BorrowCount -gt 1){Throw-SourceError -Line $expression.Line -Column $expression.Column -Message 'Returning this pointer/slice would transfer an owner with other live borrows.'}
                $borrow.Owner.Moved=$true
            }
        }
        $null = Expect-Text -Text ';' -Description "';' after return statement"
        return (New-Statement -Kind 'Return' -Expression $expression -Line $token.Line -Column $token.Column)
    }
    if (@('print', 'let', 'fn', 'return', 'import', 'if', 'else', 'while', 'true', 'false', 'break', 'continue','struct') -contains $token.Text) { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'Reserved keyword cannot be used as a variable name.' }
    $nameToken = Move-NextToken; $name = [string]$nameToken.Text
    $symbol = Find-Variable -Name $name
    if ($null -eq $symbol) { Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message ("Cannot assign to undefined variable '{0}'. Use let to declare it first." -f $name) }
    Assert-VariableUsable -Symbol $symbol -Line $nameToken.Line -Column $nameToken.Column
    if(Test-CurrentText '->'){
        $arrow=Move-NextToken
        if(-not (Test-PointerType -Type $symbol.Type)){Throw-SourceError -Line $arrow.Line -Column $arrow.Column -Message 'The -> operator requires a typed Ptr<T> value.'}
        $base=New-AstNode -Kind 'Variable' -Type $symbol.Type -Name $name -Slot $symbol.Slot -Symbol $symbol -BorrowOrigin $symbol.BorrowOrigin -BorrowOwner $symbol.BorrowOwner -Line $nameToken.Line -Column $nameToken.Column
        $deref=New-AstNode -Kind 'Dereference' -Type (Get-PointerElementType -Type $symbol.Type) -Operand $base -BorrowOrigin $symbol.BorrowOrigin -BorrowOwner $symbol.BorrowOwner -Line $arrow.Line -Column $arrow.Column
        if(-not (Test-StructType -Type $deref.Type)){Throw-SourceError -Line $arrow.Line -Column $arrow.Column -Message 'The -> operator requires Ptr<Struct>.'}
        $target=Parse-StructFieldSuffix -BaseNode $deref -FirstDotConsumed $true
        if(-not (Test-CurrentText '=')){$next=Get-CurrentToken;Throw-SourceError -Line $next.Line -Column $next.Column -Message 'Expected = after pointer field path.'}
        Move-NextToken|Out-Null;$value=Parse-Expression;Validate-ConstantArithmetic -Node $value;$null=Expect-Text -Text ';' -Description "';' after pointer field assignment"
        if($target.Type -ne $value.Type){Throw-SourceError -Line $value.Line -Column $value.Column -Message ("Pointer field assignment type mismatch: expected {0}, received {1}." -f $target.Type,$value.Type)}
        return (New-Statement -Kind 'LValueAssign' -Target $target -Type $target.Type -Expression $value -Line $target.Line -Column $target.Column)
    }
    if(Test-CurrentText '.'){
        $base=New-AstNode -Kind 'Variable' -Type $symbol.Type -Name $name -Slot $symbol.Slot -ByReference ([bool]$symbol.ByReference) -Symbol $symbol -BorrowOrigin $symbol.BorrowOrigin -BorrowOwner $symbol.BorrowOwner -Line $nameToken.Line -Column $nameToken.Column
        $target=Parse-StructFieldSuffix -BaseNode $base
        if(-not (Test-CurrentText '=')){$next=Get-CurrentToken;Throw-SourceError -Line $next.Line -Column $next.Column -Message 'Expected = after struct field path.'}
        Move-NextToken|Out-Null;$value=Parse-Expression;Validate-ConstantArithmetic -Node $value;$null=Expect-Text -Text ';' -Description "';' after struct field assignment"
        if($target.Type -ne $value.Type){Throw-SourceError -Line $value.Line -Column $value.Column -Message ("Struct field assignment requires {0}; received {1}." -f $target.Type,$value.Type)}
        if((Test-StructType -Type $target.Type) -and -not (Test-StructLValue -Node $value) -and $value.Kind -ne 'StructLiteral' -and -not ($value.Kind -eq 'Call' -and (Test-StructType -Type $value.Type))){Throw-SourceError -Line $value.Line -Column $value.Column -Message 'Struct field assignment requires an addressable struct, struct literal, or struct-returning function.'}
        return (New-Statement -Kind 'StructFieldAssign' -Name $name -Type $target.Type -Slot $symbol.Slot -IndexExpression $target -Expression $value -Line $nameToken.Line -Column $nameToken.Column)
    }
    if (Test-CurrentText '[') {
        if (-not (Test-DescriptorType -Type $symbol.Type)) { $next = Get-CurrentToken; Throw-SourceError -Line $next.Line -Column $next.Column -Message 'Indexed assignment requires a mutable Byte[], Int64[] or Slice<T> descriptor.' }
        if(Test-ArrayType -Type $symbol.Type){Assert-OwnerNotBorrowed -Symbol $symbol -Line $nameToken.Line -Column $nameToken.Column}
        Move-NextToken | Out-Null
        $indexExpression = Parse-Expression
        if (-not (Test-NumericType -Type $indexExpression.Type) -or (Get-PrimitiveTypeInfo -Type $indexExpression.Type).Size -eq 8) {
            Throw-SourceError -Line $indexExpression.Line -Column $indexExpression.Column -Message 'Array indices must be 32-bit numeric expressions.'
        }
        $null = Expect-Text -Text ']' -Description "']' after array assignment index"
        $null = Expect-Text -Text '=' -Description "'=' after array index"
        $valueExpression = Parse-Expression
        Validate-ConstantArithmetic -Node $valueExpression
        $null = Expect-Text -Text ';' -Description "';' after array element assignment"
        $elementType = Get-DescriptorElementType -Type $symbol.Type
        if ($valueExpression.Type -ne $elementType) { Throw-SourceError -Line $valueExpression.Line -Column $valueExpression.Column -Message ("Array element assignment requires {0}; received {1}." -f $elementType, $valueExpression.Type) }
        $arrayNode = New-AstNode -Kind 'Variable' -Type $symbol.Type -Name $name -Slot $symbol.Slot -ByReference ([bool]$symbol.ByReference) -BorrowOrigin $symbol.BorrowOrigin -BorrowOwner $symbol.BorrowOwner -Symbol $symbol -Line $nameToken.Line -Column $nameToken.Column
        return (New-Statement -Kind 'IndexAssign' -Name $name -Type $symbol.Type -Slot $symbol.Slot -Expression $arrayNode -IndexExpression $indexExpression -ValueExpression $valueExpression -Line $nameToken.Line -Column $nameToken.Column)
    }
    if (-not (Test-CurrentText '=')) { $next = Get-CurrentToken; Throw-SourceError -Line $next.Line -Column $next.Column -Message ("Expected '=' or '[' after variable name '{0}'." -f $name) }
    Move-NextToken | Out-Null; $expression = Parse-Expression; Validate-ConstantArithmetic -Node $expression; $null = Expect-Text -Text ';' -Description "';' after assignment"
    if($expression.Type -eq 'Null' -and (Test-PointerType -Type $symbol.Type)){$expression.Type=$symbol.Type}
    if ($symbol.Type -ne $expression.Type) {
        if((Test-PointerType -Type $symbol.Type) -or (Test-PointerType -Type $expression.Type)){Throw-SourceError -Line $expression.Line -Column $expression.Column -Message ("Pointer type mismatch: cannot assign {0} to {1}." -f $expression.Type,$symbol.Type)}
        Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message ("Assignment changes variable '{0}' from {1} to {2}; variable types are fixed after declaration." -f $name, $symbol.Type, $expression.Type)
    }
    if(Test-ArrayType -Type $symbol.Type){
        Assert-OwnerNotBorrowed -Symbol $symbol -Line $nameToken.Line -Column $nameToken.Column
        if($expression.Kind -ne 'Variable' -or -not (Test-ArrayType -Type $expression.Type)){Throw-SourceError -Line $expression.Line -Column $expression.Column -Message 'Owned array reassignment requires moving another named owned buffer.'}
        Assert-VariableUsable -Symbol $expression.Symbol -Line $expression.Line -Column $expression.Column
        Assert-OwnerNotBorrowed -Symbol $expression.Symbol -Line $expression.Line -Column $expression.Column
        $expression.Symbol.Moved=$true;$symbol.OwnedBuffer=$true;$symbol.BorrowCount=0
    }
    if((Test-PointerType -Type $symbol.Type) -or (Test-SliceType -Type $symbol.Type)){
        $borrow=Get-ExpressionBorrowInfo -Node $expression
        Assert-BorrowScope -BorrowInfo $borrow -DestinationScopeDepth ([int]$symbol.ScopeDepth) -Line $expression.Line -Column $expression.Column
        Unregister-BorrowBinding -BorrowSymbol $symbol
        $symbol.BorrowOrigin=$borrow.Origin;$symbol.BorrowOwner=$borrow.Owner
        Register-BorrowBinding -BorrowSymbol $symbol
    }
    return (New-Statement -Kind 'Assign' -Name $name -Type $symbol.Type -Slot $symbol.Slot -Expression $expression -Line $nameToken.Line -Column $nameToken.Column)
}
function Test-StatementsAlwaysReturn {
    param([object[]] $Statements)
    foreach ($statement in $Statements) {
        if ($statement.Kind -eq 'Return') { return $true }
        if ($statement.Kind -eq 'Block' -and (Test-StatementsAlwaysReturn -Statements $statement.Statements)) { return $true }
        if ($statement.Kind -eq 'If' -and $statement.ElseStatements.Count -gt 0 -and
            (Test-StatementsAlwaysReturn -Statements $statement.Statements) -and
            (Test-StatementsAlwaysReturn -Statements $statement.ElseStatements)) { return $true }
    }
    return $false
}
function Parse-FunctionDeclaration {
    $oldScopes = $script:Scopes; $oldContext = $script:ActiveContext; $oldFunction = $script:CurrentFunction
    $oldBlockDepth = $script:BlockDepth; $oldLoopDepth = $script:LoopDepth
    $fnToken = Move-NextToken; $nameToken = Move-NextToken; $name = [string]$nameToken.Text
    if (-not $script:Functions.ContainsKey($name)) { Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message ("Function '{0}' was not registered during declaration scan." -f $name) }
    $func = $script:Functions[$name]
    if (-not [string]::Equals($func.ModulePath, $script:CurrentModule.Path, [System.StringComparison]::OrdinalIgnoreCase)) { Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message 'Internal module/function ownership mismatch.' }
    $null = Expect-Text -Text '(' -Description "'(' after function name"
    $paramNames = [System.Collections.Generic.List[object]]::new()
    if (-not (Test-CurrentText ')')) {
        while ($true) {
            $paramToken = Get-CurrentToken
            if ($paramToken.Kind -ne 'Identifier') { Throw-SourceError -Line $paramToken.Line -Column $paramToken.Column -Message 'Expected a parameter name.' }
            Move-NextToken | Out-Null
            $parameterType = 'Integer'
            if (Test-CurrentText ':') {
                Move-NextToken | Out-Null
                $typeToken = Get-CurrentToken
                if ($typeToken.Kind -ne 'Identifier') { Throw-SourceError -Line $typeToken.Line -Column $typeToken.Column -Message 'Expected a primitive, pointer, slice, array, or struct parameter type after :.' }
                $parameterType = Resolve-DeclaredTypeFromCurrent
            }
            $paramNames.Add([pscustomobject]@{ Text=[string]$paramToken.Text; Type=$parameterType; Line=[int]$paramToken.Line; Column=[int]$paramToken.Column })
            if (Test-CurrentText ',') { Move-NextToken | Out-Null; continue }; break
        }
    }
    $null = Expect-Text -Text ')' -Description "')' after parameters"
    $returnType = 'Integer'
    if (Test-CurrentText ':') {
        Move-NextToken | Out-Null
        $returnToken = Get-CurrentToken
        if ($returnToken.Kind -ne 'Identifier') { Throw-SourceError -Line $returnToken.Line -Column $returnToken.Column -Message 'Expected a primitive, pointer, slice, array, or struct return type after :.' }
        $returnType = Resolve-DeclaredTypeFromCurrent
    }
    if ($paramNames.Count -ne $func.Parameters.Count -or $returnType -ne $func.ReturnType) { Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message 'Function signature changed between declaration scan and parse.' }
    for ($i = 0; $i -lt $paramNames.Count; $i++) {
        if ($paramNames[$i].Text -cne $func.Parameters[$i].Text -or $paramNames[$i].Type -cne $func.Parameters[$i].Type) { Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message 'Function parameter list changed between declaration scan and parse.' }
    }
    $open = Expect-Text -Text '{' -Description "'{' before function body"
    $script:Scopes = [System.Collections.Generic.List[object]]::new(); Push-Scope; $script:BlockDepth = 0; $script:LoopDepth = 0; $script:CurrentFunction = $func
    $context = [pscustomobject]@{ Name = $name; SlotCount = $(if((Test-StructType -Type $func.ReturnType) -or (Test-SliceType -Type $func.ReturnType)){1}else{0}); TempSlots = 0; ScratchPosition = 0; FrameSize = 0; Statements = [System.Collections.Generic.List[object]]::new() }
    $script:ActiveContext = $context
    for ($i = 0; $i -lt $paramNames.Count; $i++) {
        $pt = $func.Parameters[$i]
        $returnShift=if((Test-StructType -Type $func.ReturnType) -or (Test-SliceType -Type $func.ReturnType)){1}else{0}
        $byReference=([bool](Test-StructType -Type $pt.Type) -or [bool](Test-DescriptorType -Type $pt.Type))
        $symbol = Declare-Variable -Name $paramNames[$i].Text -Type $pt.Type -Line $pt.Line -Column $pt.Column -ByReference $byReference
        $symbol.IsParameter=$true
        if(Test-ArrayType -Type $pt.Type){$symbol.OwnedBuffer=$true}
        if((Test-PointerType -Type $pt.Type) -or (Test-SliceType -Type $pt.Type)){$symbol.BorrowOrigin=$symbol}
        if ($symbol.Slot -ne ($i+$returnShift)) { throw 'Internal parameter slot assignment error.' }
    }
    while (-not (Test-CurrentText '}')) {
        $current = Get-CurrentToken
        if ($current.Kind -eq 'EOF') { Throw-SourceError -Line $open.Line -Column $open.Column -Message 'Unterminated function body; expected }.' }
        $statement = Parse-Statement
        if ([string]::Equals([Environment]::GetEnvironmentVariable('SHARNOU_BASELINE_M1_M6'), '1', [StringComparison]::Ordinal) -and $statement.Kind -eq 'Return' -and -not (Test-CurrentText '}')) {
            $next = Get-CurrentToken
            Throw-SourceError -Line $next.Line -Column $next.Column -Message 'return must be the final statement in a function in the current language subset.'
        }
        $context.Statements.Add($statement)
    }
    $null = Expect-Text -Text '}' -Description "'}' after function body"
    if (-not (Test-StatementsAlwaysReturn -Statements $context.Statements.ToArray())) {
        Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message ("Function '{0}' must return a {1} on every control-flow path." -f $name, $func.ReturnType)
    }
    $func.Context = $context; $func.BodyStatements = $context.Statements.ToArray(); $func.ReturnExpression = $null
    Pop-Scope
    $script:Scopes = $oldScopes; $script:ActiveContext = $oldContext; $script:CurrentFunction = $oldFunction
    $script:BlockDepth = $oldBlockDepth; $script:LoopDepth = $oldLoopDepth
}
function Parse-Module {
    param([object] $Module)
    $script:CurrentModule = $Module; $script:SourceDisplay = $Module.Path; $script:Tokens = $Module.Tokens; $script:TokenIndex = [int]$Module.BodyStartIndex
    while ((Get-CurrentToken).Kind -ne 'EOF') {
        $token = Get-CurrentToken
        if($token.Kind -eq 'Identifier' -and $token.Text -ceq 'struct'){
            Move-NextToken|Out-Null;$nt=Move-NextToken;if($nt.Kind -ne 'Identifier'){Throw-SourceError -Line $nt.Line -Column $nt.Column -Message 'Expected struct name.'};$null=Expect-Text -Text '{' -Description "'{' after struct name";$d=1
            while($d -gt 0){$cur=Move-NextToken;if($cur.Kind -eq 'EOF'){Throw-SourceError -Line $nt.Line -Column $nt.Column -Message 'Unterminated struct declaration.'};if($cur.Text -ceq '{'){$d++}elseif($cur.Text -ceq '}'){$d--}}
            if(Test-CurrentText ';'){Move-NextToken|Out-Null};continue
        }
        if ($token.Kind -eq 'Identifier' -and $token.Text -ceq 'fn') { Parse-FunctionDeclaration; continue }
        if (-not $Module.IsRoot) { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'Imported modules may contain function definitions and imports only; executable statements belong in the root source.' }
        $statement = Parse-Statement
        $script:MainStatements.Add($statement)
    }
}
function Get-ExpressionNodeCount {
    param([object] $Node)
    if ($null -eq $Node) { return 0 }
    $count = 1
    if ($Node.Kind -in @('Binary','Comparison','Logical','Concat','Index')) { $count += (Get-ExpressionNodeCount -Node $Node.Left); $count += (Get-ExpressionNodeCount -Node $Node.Right) }
    elseif ($Node.Kind -in @('Unary','Not','Cast','Length','NewArray')) { $count += (Get-ExpressionNodeCount -Node $Node.Operand) }
    elseif ($Node.Kind -in @('Call','Substring')) { foreach ($arg in $Node.Arguments) { $count += (Get-ExpressionNodeCount -Node $arg) } }
    elseif($Node.Kind -eq 'StructLiteral'){foreach($field in $Node.Arguments){$count += (Get-ExpressionNodeCount -Node $field.Expression)}}
    elseif($Node.Kind -eq 'AddressOf'){$count += Get-ExpressionNodeCount -Node $Node.Operand}
    elseif($Node.Kind -eq 'Dereference'){$count += Get-ExpressionNodeCount -Node $Node.Operand}
    elseif($Node.Kind -eq 'SliceRange'){$count += (Get-ExpressionNodeCount -Node $Node.Left);foreach($arg in $Node.Arguments){$count += Get-ExpressionNodeCount -Node $arg}}
    return [int]$count
}
function Get-StatementsNodeCount {
    param([object[]] $Statements, [object] $ReturnExpression = $null)
    $count = 0
    foreach ($statement in $Statements) {
        if ($null -ne $statement.Expression) { $count += (Get-ExpressionNodeCount -Node $statement.Expression) }
        if ($null -ne $statement.IndexExpression) { $count += (Get-ExpressionNodeCount -Node $statement.IndexExpression) }
        if ($null -ne $statement.ValueExpression) { $count += (Get-ExpressionNodeCount -Node $statement.ValueExpression) }
        if ($null -ne $statement.Statements -and $statement.Statements.Count -gt 0) { $count += (Get-StatementsNodeCount -Statements $statement.Statements) }
        if ($null -ne $statement.ElseStatements -and $statement.ElseStatements.Count -gt 0) { $count += (Get-StatementsNodeCount -Statements $statement.ElseStatements) }
    }
    if ($null -ne $ReturnExpression) { $count += (Get-ExpressionNodeCount -Node $ReturnExpression) }
    return [int]$count
}

# SharnouIR.v2: typed basic-block IR, dominance verifier and CFG-driven backend.
function New-IRValue { param([object]$B,[string]$Type,[string]$Op,[Alias('Args')][object[]]$Operands=@(),[object]$Meta=$null)
 if($null -eq $B.Current){throw "IR $Op has no insertion block."};if($null -eq $B.Current.PSObject.Properties['Instructions']){$props=@($B.Current.PSObject.Properties|ForEach-Object{$_.Name}) -join ',';throw "IR $Op insertion block type '$($B.Current.GetType().FullName)' has properties [$props] but no Instructions."};$id='%v{0}' -f $B.Next;$B.Next++
 if($null -eq $Meta){$Meta=[pscustomobject]@{}}
 $null=$B.Current.Instructions.Add([pscustomobject]@{Op=$Op;Result=$id;Type=$Type;Operands=@($Operands);Metadata=$Meta})
 return [pscustomobject]@{Kind='Reg';Id=$id;Type=$Type}
}
function Add-IRVoid { param([object]$B,[string]$Op,[Alias('Args')][object[]]$Operands=@(),[object]$Meta=$null)
 if($null -eq $B.Current){throw "IR $Op has no insertion block."};if($null -eq $Meta){$Meta=[pscustomobject]@{}}
 $null=$B.Current.Instructions.Add([pscustomobject]@{Op=$Op;Result=$null;Type='Void';Operands=@($Operands);Metadata=$Meta})
}
function New-IRBlock { param([object]$Builder,[string]$Label)
 if(@($Builder.Blocks|Where-Object{$_.Label -ceq $Label}).Count -gt 0){throw "Duplicate IR label $Label."}
 $blockNode=[pscustomobject]@{IRKind='BasicBlockIR';Label=$Label;Instructions=[System.Collections.Generic.List[object]]::new();Terminator=$null}
 $null=$Builder.Blocks.Add($blockNode);return $blockNode
}
function New-IRLabel { param([object]$B,[string]$Prefix) $s="{0}_{1:D3}" -f $Prefix,$B.BlockNumber;$B.BlockNumber++;return $s }
function Set-IRTerm { param([object]$B,[string]$Op,[string]$Target='',[Alias('True')][string]$TrueBlock='',[Alias('False')][string]$FalseBlock='', [object]$Condition=$null,[object]$Value=$null)
 if($null -eq $B.Current -or $null -ne $B.Current.Terminator){throw 'Invalid IR block termination.'}
 $B.Current.Terminator=[pscustomobject]@{Op=$Op;Target=$Target;TrueTarget=$TrueBlock;FalseTarget=$FalseBlock;Condition=$Condition;Operand=$Value}
}
function Add-IRLocal { param([hashtable]$Map,[int]$Slot,[string]$Name,[string]$Type,[bool]$Parameter=$false)
 $k=[string]$Slot;if($Map.ContainsKey($k)){if($Map[$k].Type -cne $Type){throw "IR slot $Slot type conflict."};return}
 $Map[$k]=[pscustomobject]@{Slot=$Slot;Name=$Name;Type=$Type;IsParameter=$Parameter;Aggregate=([bool](Test-StructType -Type $Type) -or [bool](Test-DescriptorType -Type $Type) -or $Type -eq 'String')}
}
function Scan-IRLocals { param([object[]]$Statements,[hashtable]$Map)
 foreach($s in $Statements){if($s.Kind -eq 'Let'){Add-IRLocal -Map $Map -Slot $s.Slot -Name $s.Name -Type $s.Type};if($null -ne $s.Statements){Scan-IRLocals -Statements @($s.Statements) -Map $Map};if($null -ne $s.ElseStatements){Scan-IRLocals -Statements @($s.ElseStatements) -Map $Map}}
}
function Get-IRLocalPtr { param([object]$B,[object]$N) $k=[string]$N.Slot;if(-not $B.Pointers.ContainsKey($k)){throw "IR local slot $k is not allocated."};return $B.Pointers[$k] }
function Lower-IRAddress { param([object]$B,[object]$N)
 switch([string]$N.Kind){
  'Variable' {return (Get-IRLocalPtr -B $B -N $N)}
  'StructField' {
   $base=Lower-IRAddress -B $B -N $N.Left;$st=[string]$N.Left.Type;$layout=$script:StructTypes[$st];$fname=''
   foreach($e in $layout.Fields.GetEnumerator()){if([int]$e.Value.Offset -eq [int]$N.Value -and [string]$e.Value.Type -ceq [string]$N.Type){$fname=[string]$e.Key;break}}
   if($fname -eq ''){throw "IR cannot resolve field $st at offset $($N.Value)."}
   return (New-IRValue -B $B -Op 'FieldAddr' -Type ("Ptr<{0}>" -f $N.Type) -Args @($base) -Meta ([pscustomobject]@{StructType=$st;FieldName=$fname;Offset=[int]$N.Value;FieldType=[string]$N.Type}))
  }
  'Dereference' {$p=Lower-IRExpr -B $B -N $N.Operand;Add-IRVoid -B $B -Op 'NullCheck' -Args @($p) -Meta ([pscustomobject]@{Guard='Null';Required=$true});return $p}
  'Index' {return (Lower-IRIndexAddr -B $B -N $N)}
  default {throw "IR cannot take address of $($N.Kind)."}
 }
}
function Lower-IRIndexAddr { param([object]$B,[object]$N)
 $container=Lower-IRExpr -B $B -N $N.Left;$index=Lower-IRExpr -B $B -N $N.Right
 if(Test-SliceType -Type $N.Left.Type){$el=Get-SliceElementType -Type $N.Left.Type}elseif(Test-ArrayType -Type $N.Left.Type){$el=Get-ArrayElementType -Type $N.Left.Type}else{throw "IR IndexAddr does not support $($N.Left.Type)."}
 Add-IRVoid -B $B -Op 'BoundsCheck' -Args @($container,$index) -Meta ([pscustomobject]@{Guard='Bounds';Required=$true})
 return (New-IRValue -B $B -Op 'IndexAddr' -Type ("Ptr<{0}>" -f $el) -Args @($container,$index) -Meta ([pscustomobject]@{ElementType=$el;BoundsGuard=$true;NullGuard=$true}))
}
function Lower-IRBranchCondition {
 param([object]$B,[object]$Node,[string]$TrueTarget,[string]$FalseTarget)
 if($null -eq $B.Current){throw 'IR conditional lowering has no insertion block.'}
 if([string]$Node.Kind -ceq 'Logical'){
  $next=New-IRLabel -B $B -Prefix 'logic.rhs'
  if([string]$Node.Operator -ceq '&&'){
   Lower-IRBranchCondition -B $B -Node $Node.Left -TrueTarget $next -FalseTarget $FalseTarget
  }elseif([string]$Node.Operator -ceq '||'){
   Lower-IRBranchCondition -B $B -Node $Node.Left -TrueTarget $TrueTarget -FalseTarget $next
  }else{throw "Unsupported logical operator '$($Node.Operator)'."}
  $rhs=New-IRBlock -Builder $B -Label $next;$B.Current=$rhs
  Lower-IRBranchCondition -B $B -Node $Node.Right -TrueTarget $TrueTarget -FalseTarget $FalseTarget
  return
 }
 $condition=Lower-IRExpr -B $B -N $Node
 if($condition.Type -cne 'Boolean'){$condition=New-IRValue -B $B -Op 'ToBoolean' -Type 'Boolean' -Args @($condition)}
 Set-IRTerm -B $B -Op 'CondBr' -True $TrueTarget -False $FalseTarget -Condition $condition
}
function Lower-IRLogicalValue {
 param([object]$B,[object]$N)
 if([string]$N.Kind -cne 'Logical' -or [string]$N.Operator -notin @('&&','||')){throw 'IR logical value lowering received an invalid node.'}
 $shortLabel=New-IRLabel -B $B -Prefix 'logic.short'
 $rightLabel=New-IRLabel -B $B -Prefix 'logic.rhs'
 $mergeLabel=New-IRLabel -B $B -Prefix 'logic.merge'
 $left=Lower-IRExpr -B $B -N $N.Left
 if($left.Type -cne 'Boolean'){$left=New-IRValue -B $B -Op 'ToBoolean' -Type 'Boolean' -Args @($left)}
 if([string]$N.Operator -ceq '&&'){
  Set-IRTerm -B $B -Op 'CondBr' -True $rightLabel -False $shortLabel -Condition $left
 }else{
  Set-IRTerm -B $B -Op 'CondBr' -True $shortLabel -False $rightLabel -Condition $left
 }
 $shortBlock=New-IRBlock -Builder $B -Label $shortLabel;$B.Current=$shortBlock
 $shortValue=New-IRValue -B $B -Op 'Const' -Type 'Boolean' -Meta ([pscustomobject]@{Constant=([string]$N.Operator -ceq '||')})
 Set-IRTerm -B $B -Op 'Br' -Target $mergeLabel
 $rightBlock=New-IRBlock -Builder $B -Label $rightLabel;$B.Current=$rightBlock
 $rightValue=Lower-IRExpr -B $B -N $N.Right
 if($rightValue.Type -cne 'Boolean'){$rightValue=New-IRValue -B $B -Op 'ToBoolean' -Type 'Boolean' -Args @($rightValue)}
 if($null -eq $B.Current){throw 'IR logical right-hand expression unexpectedly terminated its insertion block.'}
 $rightEnd=[string]$B.Current.Label
 Set-IRTerm -B $B -Op 'Br' -Target $mergeLabel
 $mergeBlock=New-IRBlock -Builder $B -Label $mergeLabel;$B.Current=$mergeBlock
 return (New-IRValue -B $B -Op 'Phi' -Type 'Boolean' -Args @($shortValue,$rightValue) -Meta ([pscustomobject]@{IncomingBlocks=@($shortLabel,$rightEnd);ShortCircuit=$true;Operator=[string]$N.Operator}))
}
function Get-IRBuiltinSpec {
 param([string]$Builtin)
 switch -CaseSensitive ($Builtin) {
 'AbiNonvolatileProbe' { return [pscustomobject]@{Name='sh_abi_nonvolatile_probe';ParameterTypes=@();ReturnType='Integer';RuntimeImports=@()} }
 'StringLength' { return [pscustomobject]@{Name='sh_string_length';ParameterTypes=@('String');ReturnType='Integer';RuntimeImports=@()} }
 'CommandLine' { return [pscustomobject]@{Name='command_line';ParameterTypes=@();ReturnType='String';RuntimeImports=@('GetCommandLineA','lstrlenA')} }
 'ReadFile' { return [pscustomobject]@{Name='read_file';ParameterTypes=@('String');ReturnType='String';RuntimeImports=@('CreateFileA','GetFileSizeEx','GetProcessHeap','HeapAlloc','ReadFile','CloseHandle')} }
 'WriteFile' { return [pscustomobject]@{Name='write_file';ParameterTypes=@('String','String');ReturnType='Integer';RuntimeImports=@('CreateFileA','WriteFile','CloseHandle')} }
 'StringEqual' { return [pscustomobject]@{Name='sh_string_equal';ParameterTypes=@('String','String');ReturnType='Integer';RuntimeImports=@()} }
 'Log' { return [pscustomobject]@{Name='sh_log';ParameterTypes=@('String');ReturnType='Integer';RuntimeImports=@('GetStdHandle','WriteFile')} }
 'MemoryFill' { return [pscustomobject]@{Name='sh_memory_fill';ParameterTypes=@('Integer','Integer');ReturnType='Integer';RuntimeImports=@()} }
 'MemoryByteAt' { return [pscustomobject]@{Name='sh_memory_byte_at';ParameterTypes=@('Integer');ReturnType='Integer';RuntimeImports=@()} }
 'FileExists' { return [pscustomobject]@{Name='sh_file_exists';ParameterTypes=@('String');ReturnType='Integer';RuntimeImports=@('CreateFileA','CloseHandle')} }
 'FileSize' { return [pscustomobject]@{Name='sh_file_size';ParameterTypes=@('String');ReturnType='Integer';RuntimeImports=@('CreateFileA','GetFileSizeEx','CloseHandle')} }
 'AssetReadCount' { return [pscustomobject]@{Name='sh_asset_read_count';ParameterTypes=@('String','Integer');ReturnType='Integer';RuntimeImports=@('CreateFileA','ReadFile','CloseHandle')} }
 'AssetReadByte' { return [pscustomobject]@{Name='sh_asset_read_byte';ParameterTypes=@('String','Integer');ReturnType='Integer';RuntimeImports=@('CreateFileA','ReadFile','CloseHandle')} }
 'WindowProbe' { return [pscustomobject]@{Name='sh_window_probe';ParameterTypes=@('String');ReturnType='Integer';RuntimeImports=@('GetModuleHandleA','CreateWindowExA','ShowWindow','UpdateWindow','PeekMessageA','TranslateMessage','DispatchMessageA','DestroyWindow')} }
 'WindowPump' { return [pscustomobject]@{Name='sh_window_pump_once';ParameterTypes=@();ReturnType='Integer';RuntimeImports=@('PeekMessageA','TranslateMessage','DispatchMessageA')} }
 'ThreadSyncProbe' { return [pscustomobject]@{Name='sh_thread_sync_probe';ParameterTypes=@();ReturnType='Integer';RuntimeImports=@('CreateThread','WaitForSingleObject','CloseHandle','CreateMutexA','ReleaseMutex')} }
 'D3D11RenderDemo' { return [pscustomobject]@{Name='sh_d3d11_render_demo';ParameterTypes=@('String','Integer');ReturnType='Integer';RuntimeImports=@('GetModuleHandleA','CreateWindowExA','ShowWindow','UpdateWindow','PeekMessageA','TranslateMessage','DispatchMessageA','DestroyWindow','D3D11CreateDeviceAndSwapChain','CreateDXGIFactory','QueryPerformanceCounter','QueryPerformanceFrequency','IsWindow','GetStdHandle','WriteFile','wsprintfA')} }
 default { return $null }
 }
}
function Lower-IRExpr { param([object]$B,[Alias('N')][object]$Node)
 switch([string]$Node.Kind){
  {$_ -in @('Integer','Boolean','String','Null')} {return (New-IRValue -B $B -Op 'Const' -Type $Node.Type -Meta ([pscustomobject]@{Constant=$Node.Value}))}
  'Variable' {$p=Get-IRLocalPtr -B $B -N $Node;return (New-IRValue -B $B -Op 'Load' -Type $Node.Type -Args @($p) -Meta ([pscustomobject]@{LocalSlot=$Node.Slot}))}
  'StructField' {$p=Lower-IRAddress -B $B -N $Node;return (New-IRValue -B $B -Op 'Load' -Type $Node.Type -Args @($p) -Meta ([pscustomobject]@{FieldRead=$true}))}
  'AddressOf' {return (Lower-IRAddress -B $B -N $Node.Operand)}
  'Dereference' {$p=Lower-IRExpr -B $B -N $Node.Operand;Add-IRVoid -B $B -Op 'NullCheck' -Args @($p) -Meta ([pscustomobject]@{Guard='Null';Required=$true});return (New-IRValue -B $B -Op 'Load' -Type $Node.Type -Args @($p) -Meta ([pscustomobject]@{Dereference=$true;NullGuard=$true}))}
  'Index' {
   if($Node.Left.Type -eq 'String'){$s=Lower-IRExpr -B $B -N $Node.Left;$i=Lower-IRExpr -B $B -N $Node.Right;Add-IRVoid -B $B -Op 'BoundsCheck' -Args @($s,$i) -Meta ([pscustomobject]@{Guard='Bounds';StringIndex=$true});return (New-IRValue -B $B -Op 'StringIndex' -Type 'UInt8' -Args @($s,$i) -Meta ([pscustomobject]@{BoundsGuard=$true}))}
   $p=Lower-IRIndexAddr -B $B -N $Node;return (New-IRValue -B $B -Op 'Load' -Type $Node.Type -Args @($p) -Meta ([pscustomobject]@{IndexedRead=$true;BoundsGuard=$true;NullGuard=$true}))
  }
  'Binary' {$a=Lower-IRExpr -B $B -N $Node.Left;$z=Lower-IRExpr -B $B -N $Node.Right;$op=switch($Node.Operator){'+'{'Add'}'-'{'Subtract'}'*'{'Multiply'}'/'{'Divide'}default{throw "IR binary operator $($Node.Operator) unsupported."}};return (New-IRValue -B $B -Op $op -Type $Node.Type -Args @($a,$z))}
  'Comparison' {$a=Lower-IRExpr -B $B -N $Node.Left;$z=Lower-IRExpr -B $B -N $Node.Right;return (New-IRValue -B $B -Op 'Compare' -Type 'Boolean' -Args @($a,$z) -Meta ([pscustomobject]@{Operator=$Node.Operator}))}
  'Logical' {return (Lower-IRLogicalValue -B $B -N $Node)}
  'Not' {$a=Lower-IRExpr -B $B -N $Node.Operand;return (New-IRValue -B $B -Op 'Not' -Type 'Boolean' -Args @($a))}
  'Unary' {$a=Lower-IRExpr -B $B -N $Node.Operand;return (New-IRValue -B $B -Op 'Negate' -Type $Node.Type -Args @($a))}
  'Cast' {$a=Lower-IRExpr -B $B -N $Node.Operand;$op=if($Node.Value){'TruncCast'}else{'CheckedCast'};return (New-IRValue -B $B -Op $op -Type $Node.Type -Args @($a))}
  'Call' {
   $callee=[string]$Node.Name
   if($script:Functions.ContainsKey($callee)){
    $f=$script:Functions[$callee];$pt=@($f.Parameters|ForEach-Object{$_.Type})
    if($Node.Arguments.Count -ne $pt.Count){throw "IR call '$callee' argument count differs from its declared signature."}
    $argValues=[System.Collections.Generic.List[object]]::new();$byRef=[System.Collections.Generic.List[int]]::new()
    for($ai=0;$ai -lt $Node.Arguments.Count;$ai++){
     $argNode=$Node.Arguments[$ai]
     if(Test-StructType -Type ([string]$pt[$ai])){
      if([string]$argNode.Type -cne [string]$pt[$ai]){throw "IR call '$callee' struct argument $ai has a mismatched source type."}
      $argValues.Add((Lower-IRAddress -B $B -N $argNode));$byRef.Add($ai)
     }else{$argValues.Add((Lower-IRExpr -B $B -N $argNode))}
    }
    $op=if((Test-StructType -Type $f.ReturnType) -or (Test-SliceType -Type $f.ReturnType)){'CallSRet'}else{'CallDirect'}
    return (New-IRValue -B $B -Op $op -Type $f.ReturnType -Args $argValues.ToArray() -Meta ([pscustomobject]@{Callee=$callee;ParameterTypes=$pt;ByRefParameterIndices=$byRef.ToArray();ReturnType=$f.ReturnType;Intrinsic=$false;CallingConvention='SharnouInternal'}))
   }
   if($script:Builtins.ContainsKey($callee)){
    $f=$script:Builtins[$callee];$spec=Get-IRBuiltinSpec -Builtin ([string]$f.Builtin)
    if($null -eq $spec -or $spec.Name -cne $callee){throw "IR builtin registry mismatch for '$callee'."}
    $argValues=[System.Collections.Generic.List[object]]::new()
    foreach($builtinArg in $Node.Arguments){$argValues.Add((Lower-IRExpr -B $B -N $builtinArg))}
    return (New-IRValue -B $B -Op 'RuntimeBuiltin' -Type $spec.ReturnType -Args $argValues.ToArray() -Meta ([pscustomobject]@{Callee=$callee;Builtin=$f.Builtin;ParameterTypes=@($spec.ParameterTypes);ReturnType=$spec.ReturnType;RuntimeImports=@($spec.RuntimeImports);Intrinsic=$true;CallingConvention='Win64RuntimeBuiltin'}))
   }
   throw "IR call target $callee is not declared."
  }
  'NewArray' {$arrayLength=Lower-IRExpr -B $B -N $Node.Operand;return (New-IRValue -B $B -Op 'ArrayAlloc' -Type $Node.Type -Args @($arrayLength) -Meta ([pscustomobject]@{ElementType=(Get-ArrayElementType -Type $Node.Type)}))}
  'SliceRange' {$s=Lower-IRExpr -B $B -N $Node.Left;$a=Lower-IRExpr -B $B -N $Node.Arguments[0];$z=Lower-IRExpr -B $B -N $Node.Arguments[1];Add-IRVoid -B $B -Op 'BoundsCheck' -Args @($s,$a,$z) -Meta ([pscustomobject]@{Guard='Bounds';Range=$true});return (New-IRValue -B $B -Op 'SliceMake' -Type $Node.Type -Args @($s,$a,$z) -Meta ([pscustomobject]@{BoundsGuard=$true}))}
  'Length' {$a=Lower-IRExpr -B $B -N $Node.Operand;return (New-IRValue -B $B -Op 'Len' -Type 'Integer' -Args @($a))}
  'StructLiteral' {$argValues=[System.Collections.Generic.List[object]]::new();$fields=[System.Collections.Generic.List[object]]::new();foreach($f in $Node.Arguments){$argValues.Add((Lower-IRExpr -B $B -N $f.Expression));$fields.Add([pscustomobject]@{Name=$f.Name;Type=$f.Type;Offset=$f.Offset})};return (New-IRValue -B $B -Op 'AggregateInit' -Type $Node.Type -Args $argValues.ToArray() -Meta ([pscustomobject]@{Fields=$fields.ToArray()}))}
  'Concat' {$a=Lower-IRExpr -B $B -N $Node.Left;$z=Lower-IRExpr -B $B -N $Node.Right;return (New-IRValue -B $B -Op 'StringConcat' -Type 'String' -Args @($a,$z))}
  'Substring' {$argValues=[System.Collections.Generic.List[object]]::new();foreach($a in $Node.Arguments){$argValues.Add((Lower-IRExpr -B $B -N $a))};Add-IRVoid -B $B -Op 'StringRangeCheck' -Args $argValues.ToArray() -Meta ([pscustomobject]@{Guard='Bounds';Operation='Substring'});return (New-IRValue -B $B -Op 'Substring' -Type 'String' -Args $argValues.ToArray() -Meta ([pscustomobject]@{BoundsGuard=$true}))}
  default {throw "IR expression kind '$($Node.Kind)' is not supported."}
 }
}
function Lower-IRStmt { param([object]$B,[Alias('S')][object]$Statement)
 if($null -eq $B.Current){return}
 switch([string]$Statement.Kind){
  'Block' {foreach($s in $Statement.Statements){Lower-IRStmt -B $B -S $s};return}
  'If' {
   $tl=New-IRLabel -B $B -Prefix 'if.then';$el=New-IRLabel -B $B -Prefix 'if.else';$ml=New-IRLabel -B $B -Prefix 'if.merge'
   if($Statement.ElseStatements.Count -eq 0){
    Lower-IRBranchCondition -B $B -Node $Statement.Expression -TrueTarget $tl -FalseTarget $ml
    $tb=New-IRBlock -Builder $B -Label $tl;$B.Current=$tb
    foreach($s in $Statement.Statements){Lower-IRStmt -B $B -S $s}
    if($null -ne $B.Current){Set-IRTerm -B $B -Op 'Br' -Target $ml}
    $mb=New-IRBlock -Builder $B -Label $ml;$B.Current=$mb;return
   }
   Lower-IRBranchCondition -B $B -Node $Statement.Expression -TrueTarget $tl -FalseTarget $el
   $tb=New-IRBlock -Builder $B -Label $tl;$B.Current=$tb
   foreach($s in $Statement.Statements){Lower-IRStmt -B $B -S $s};$te=$B.Current
   $eb=New-IRBlock -Builder $B -Label $el;$B.Current=$eb
   foreach($s in $Statement.ElseStatements){Lower-IRStmt -B $B -S $s};$ee=$B.Current
   if($null -ne $te -or $null -ne $ee){
    $mb=New-IRBlock -Builder $B -Label $ml
    if($null -ne $te){$B.Current=$te;Set-IRTerm -B $B -Op 'Br' -Target $ml}
    if($null -ne $ee){$B.Current=$ee;Set-IRTerm -B $B -Op 'Br' -Target $ml}
    $B.Current=$mb
   }else{$B.Current=$null}
   return
  }
  'While' {
   $cl=New-IRLabel -B $B -Prefix 'while.cond';$bl=New-IRLabel -B $B -Prefix 'while.body';$xl=New-IRLabel -B $B -Prefix 'while.exit'
   Set-IRTerm -B $B -Op 'Br' -Target $cl
   $cb=New-IRBlock -Builder $B -Label $cl;$B.Current=$cb
   Lower-IRBranchCondition -B $B -Node $Statement.Expression -TrueTarget $bl -FalseTarget $xl
   $bb=New-IRBlock -Builder $B -Label $bl;$B.Current=$bb
   $B.Loops.Add([pscustomobject]@{Continue=$cl;Break=$xl})
   try{foreach($s in $Statement.Statements){Lower-IRStmt -B $B -S $s}}
   finally{if($B.Loops.Count -gt 0){$B.Loops.RemoveAt($B.Loops.Count-1)}}
   if($null -ne $B.Current){Set-IRTerm -B $B -Op 'Br' -Target $cl}
   $xb=New-IRBlock -Builder $B -Label $xl;$B.Current=$xb;return
  }
  'Break' {$loop=$B.Loops[$B.Loops.Count-1];Set-IRTerm -B $B -Op 'Br' -Target $loop.Break;$B.Current=$null;return}
  'Continue' {$loop=$B.Loops[$B.Loops.Count-1];Set-IRTerm -B $B -Op 'Br' -Target $loop.Continue;$B.Current=$null;return}
  'Let' {$v=Lower-IRExpr -B $B -N $Statement.Expression;$p=$B.Pointers[[string]$Statement.Slot];Add-IRVoid -B $B -Op 'Store' -Args @($p,$v) -Meta ([pscustomobject]@{LocalSlot=$Statement.Slot});return}
  'Assign' {$v=Lower-IRExpr -B $B -N $Statement.Expression;$p=$B.Pointers[[string]$Statement.Slot];Add-IRVoid -B $B -Op 'Store' -Args @($p,$v) -Meta ([pscustomobject]@{LocalSlot=$Statement.Slot});return}
  'LValueAssign' {$p=Lower-IRAddress -B $B -N $Statement.Target;$v=Lower-IRExpr -B $B -N $Statement.Expression;Add-IRVoid -B $B -Op 'Store' -Args @($p,$v) -Meta ([pscustomobject]@{PointeeStore=$true;Guarded=$true});return}
  'StructFieldAssign' {$p=Lower-IRAddress -B $B -N $Statement.IndexExpression;$v=Lower-IRExpr -B $B -N $Statement.Expression;Add-IRVoid -B $B -Op 'Store' -Args @($p,$v) -Meta ([pscustomobject]@{PointeeStore=$true;Guarded=$true});return}
  'IndexAssign' {$n=[pscustomobject]@{Kind='Index';Left=$Statement.Expression;Right=$Statement.IndexExpression};$p=Lower-IRIndexAddr -B $B -N $n;$v=Lower-IRExpr -B $B -N $Statement.ValueExpression;Add-IRVoid -B $B -Op 'Store' -Args @($p,$v) -Meta ([pscustomobject]@{IndexedWrite=$true;BoundsGuard=$true;NullGuard=$true});return}
  'Print' {$v=Lower-IRExpr -B $B -N $Statement.Expression;Add-IRVoid -B $B -Op 'Print' -Args @($v) -Meta ([pscustomobject]@{ValueType=$Statement.Expression.Type});return}
  'Return' {$v=$null;if($null -ne $Statement.Expression){$v=Lower-IRExpr -B $B -N $Statement.Expression};$B.Returns.Add([pscustomobject]@{Block=[string]$B.Current.Label;Value=$v});Set-IRTerm -B $B -Op 'Br' -Target 'epilogue';$B.Current=$null;return}
  default {throw "IR statement kind '$($Statement.Kind)' is not supported."}
 }
}
function New-IRFunction { param([string]$Name,[object[]]$Params,[string]$ReturnType,[object[]]$Statements,[Alias('Entry')][bool]$IsEntry=$false,[int]$Index=0)
 $B=[pscustomobject]@{Name=$Name;ReturnType=$ReturnType;Entry=$IsEntry;Index=$Index;Blocks=[System.Collections.Generic.List[object]]::new();Current=$null;Next=0;BlockNumber=0;Pointers=[System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal);Loops=[System.Collections.Generic.List[object]]::new();Returns=[System.Collections.Generic.List[object]]::new()}
 $entry=New-IRBlock -Builder $B -Label 'entry';$B.Current=$entry;$slots=@{};$shift=if((Test-StructType -Type $ReturnType) -or (Test-SliceType -Type $ReturnType)){1}else{0}
 for($i=0;$i -lt $Params.Count;$i++){Add-IRLocal -Map $slots -Slot ($i+$shift) -Name $Params[$i].Text -Type $Params[$i].Type -Parameter $true}
 Scan-IRLocals -Statements $Statements -Map $slots;$locals=@($slots.Values|Sort-Object Slot)
 foreach($l in $locals){$B.Pointers[[string]$l.Slot]=New-IRValue -B $B -Op 'Alloca' -Type ("Ptr<{0}>" -f $l.Type) -Meta ([pscustomobject]@{StorageType=$l.Type;Slot=$l.Slot;Aggregate=$l.Aggregate})}
 $pr=[System.Collections.Generic.List[object]]::new()
 for($i=0;$i -lt $Params.Count;$i++){$p=$Params[$i];$v=New-IRValue -B $B -Op 'Param' -Type $p.Type -Meta ([pscustomobject]@{Index=$i;Name=$p.Text});$slot=$i+$shift;Add-IRVoid -B $B -Op 'Store' -Args @($B.Pointers[[string]$slot],$v) -Meta ([pscustomobject]@{ParameterSlot=$slot});$pr.Add([pscustomobject]@{Name=$p.Text;Type=$p.Type;Index=$i;Slot=$slot})}
 foreach($s in $Statements){Lower-IRStmt -B $B -S $s}
 if($null -ne $B.Current){if($IsEntry){Set-IRTerm -B $B -Op 'Br' -Target 'epilogue'}else{throw "IR function '$Name' has an unterminated return path."}}
 $epilogue=New-IRBlock -Builder $B -Label 'epilogue';$B.Current=$epilogue;$returnValue=$null
 if($ReturnType -cne 'Void'){
  if($B.Returns.Count -eq 0){throw "IR function '$Name' has no return value for $ReturnType."}
  $incomingValues=@($B.Returns|ForEach-Object{$_.Value});$incomingBlocks=@($B.Returns|ForEach-Object{$_.Block})
  foreach($v in $incomingValues){if($null -eq $v -or $v.Type -cne $ReturnType){throw "IR function '$Name' has a return value that does not match $ReturnType."}}
  $returnValue=New-IRValue -B $B -Type $ReturnType -Op 'Phi' -Args $incomingValues -Meta ([pscustomobject]@{IncomingBlocks=$incomingBlocks})
 }
 Set-IRTerm -B $B -Op 'Ret' -Value $returnValue;$B.Current=$null
 return [pscustomobject]@{IRKind='FunctionIR';Name=$Name;ReturnType=$ReturnType;EntryBlock='entry';Parameters=$pr.ToArray();LocalSlots=$locals;BasicBlocks=$B.Blocks.ToArray();Blocks=$B.Blocks.ToArray();IsEntry=$IsEntry;Index=$Index}
}
function Set-IRFunctionLayout {
 param([object]$Function,[object]$Context)
 if($null -eq $Context){throw "IR function $($Function.Name) has no frame context."}
 $spillDefinitions=[System.Collections.Generic.List[object]]::new()
 foreach($block in $Function.Blocks){foreach($instruction in $block.Instructions){if($null -ne $instruction.Result -and $instruction.Op -cne 'Alloca'){$spillDefinitions.Add($instruction)}}}
 $requiredTemps=[Math]::Max([int]$Context.TempSlots,([int]$spillDefinitions.Count+1))
 if($requiredTemps -gt [int]$Context.TempSlots){
  $Context.TempSlots=$requiredTemps
  $Context.ScratchPosition=[int](0x80+([int]$Context.SlotCount*16)+([int]$Context.TempSlots*16))
  $requiredFrame=[int]($Context.ScratchPosition+0x1010)
  $Context.FrameSize=Align-Up -Value $requiredFrame -Alignment 0x10
  if($Context.FrameSize -gt 0x100000){throw "IR spill layout makes function $($Function.Name) exceed the 1 MiB frame limit."}
 }
 $frameSize=[int]$Context.FrameSize
 foreach($local in @($Function.LocalSlots)){
  $info=Get-LanguageTypeInfo -Type ([string]$local.Type)
  if($null -eq $info){throw "IR local $($local.Name) has unknown type $($local.Type)."}
  $units=1
  if(-not [bool]$local.IsParameter -and [bool]$info.IsStruct){$units=[Math]::Max(1,[int][Math]::Ceiling([double]$info.Size/16.0))}
  $position=[int](0x80+([int]$local.Slot*16))
  $local | Add-Member -NotePropertyName Size -NotePropertyValue ([int]$info.Size) -Force
  $local | Add-Member -NotePropertyName Alignment -NotePropertyValue ([int]$info.Alignment) -Force
  $local | Add-Member -NotePropertyName Units -NotePropertyValue ([int]$units) -Force
  $local | Add-Member -NotePropertyName SlotPosition -NotePropertyValue $position -Force
  $local | Add-Member -NotePropertyName FrameOffset -NotePropertyValue ([int]($position-$frameSize)) -Force
  $local | Add-Member -NotePropertyName StorageMode -NotePropertyValue ($(if([bool]$local.IsParameter -and ([bool]$info.IsStruct -or (Test-DescriptorType -Type ([string]$local.Type)))){'IndirectParameter'}else{'Inline'})) -Force
 }
 $hasSret=[bool](Test-StructType -Type ([string]$Function.ReturnType))
 $hasHiddenResult=[bool]($hasSret -or (Test-SliceType -Type ([string]$Function.ReturnType)))
 $abiRegisters=@('RCX','RDX','R8','R9')
 foreach($parameter in @($Function.Parameters)){
  $abiIndex=[int]$parameter.Index+[int]$(if($hasHiddenResult){1}else{0})
  $register=$null;$stackOffset=$null
  if($abiIndex -lt 4){$register=[string]$abiRegisters[$abiIndex]}else{$stackOffset=[int](0x30+(($abiIndex-4)*8))}
  $position=[int](0x80+([int]$parameter.Slot*16))
  $parameter | Add-Member -NotePropertyName AbiIndex -NotePropertyValue $abiIndex -Force
  $parameter | Add-Member -NotePropertyName Register -NotePropertyValue $register -Force
  $parameter | Add-Member -NotePropertyName StackOffset -NotePropertyValue $stackOffset -Force
  $parameter | Add-Member -NotePropertyName FrameSlotPosition -NotePropertyValue $position -Force
  $parameter | Add-Member -NotePropertyName FrameOffset -NotePropertyValue ([int]($position-$frameSize)) -Force
  $parameter | Add-Member -NotePropertyName Indirect -NotePropertyValue ([bool]((Test-StructType -Type ([string]$parameter.Type)) -or (Test-DescriptorType -Type ([string]$parameter.Type)))) -Force
 }
 $hiddenResultSlot=$null
 if($hasHiddenResult){
  $hiddenInfo=Get-LanguageTypeInfo -Type ([string]$Function.ReturnType)
  if($null -eq $hiddenInfo){throw "IR function $($Function.Name) has unsupported hidden return type $($Function.ReturnType)."}
  $hiddenResultSlot=[pscustomobject]@{
   Kind=$(if($hasSret){'Sret'}else{'SliceResult'});Type=[string]$Function.ReturnType
   Size=[int]$hiddenInfo.Size;Alignment=[int]$hiddenInfo.Alignment
   Slot=0;SlotPosition=0x80;FrameOffset=[int](0x80-$frameSize)
   Passing='CallerProvidedPointer';AbiRegister='RCX'
  }
 }
 $registerSlots=[System.Collections.Generic.List[object]]::new()
 $spillIndex=0
 foreach($block in $Function.Blocks){
  foreach($instruction in $block.Instructions){
   if($null -eq $instruction.Result){continue}
   if($instruction.Op -ceq 'Alloca'){
    $slot=[int]$instruction.Metadata.Slot
    $position=[int](0x80+($slot*16))
    $storageClass='LocalStorage'
   }else{
    $position=[int](0x80+([int]$Context.SlotCount*16)+($spillIndex*16))
    $spillIndex++
    $storageClass='Spill'
   }
   $registerSlots.Add([pscustomobject]@{
    Id=[string]$instruction.Result;Type=[string]$instruction.Type;DefinitionOp=[string]$instruction.Op
    SlotPosition=$position;FrameOffset=[int]($position-$frameSize);StorageClass=$storageClass
   })
  }
 }
 $Function | Add-Member -NotePropertyName FrameSize -NotePropertyValue $frameSize -Force
 $Function | Add-Member -NotePropertyName HasSret -NotePropertyValue $hasSret -Force
 $Function | Add-Member -NotePropertyName HasHiddenResultSlot -NotePropertyValue $hasHiddenResult -Force
 $Function | Add-Member -NotePropertyName HiddenResultSlot -NotePropertyValue $hiddenResultSlot -Force
 $Function | Add-Member -NotePropertyName RegisterSlots -NotePropertyValue $registerSlots.ToArray() -Force
}
function Get-IRRuntimeImportTable {
 $specs=@(
  [pscustomobject]@{Name='GetStdHandle';Dll='KERNEL32.dll';IatOffset=0x70},
  [pscustomobject]@{Name='WriteFile';Dll='KERNEL32.dll';IatOffset=0x78},
  [pscustomobject]@{Name='ExitProcess';Dll='KERNEL32.dll';IatOffset=0x80},
  [pscustomobject]@{Name='wsprintfA';Dll='USER32.dll';IatOffset=0x90},
  [pscustomobject]@{Name='CreateFileA';Dll='KERNEL32.dll';IatOffset=0xA0},
  [pscustomobject]@{Name='GetFileSizeEx';Dll='KERNEL32.dll';IatOffset=0xA8},
  [pscustomobject]@{Name='ReadFile';Dll='KERNEL32.dll';IatOffset=0xB0},
  [pscustomobject]@{Name='CloseHandle';Dll='KERNEL32.dll';IatOffset=0xB8},
  [pscustomobject]@{Name='GetModuleHandleA';Dll='KERNEL32.dll';IatOffset=0xC0},
  [pscustomobject]@{Name='CreateThread';Dll='KERNEL32.dll';IatOffset=0xC8},
  [pscustomobject]@{Name='WaitForSingleObject';Dll='KERNEL32.dll';IatOffset=0xD0},
  [pscustomobject]@{Name='CreateMutexA';Dll='KERNEL32.dll';IatOffset=0xD8},
  [pscustomobject]@{Name='ReleaseMutex';Dll='KERNEL32.dll';IatOffset=0xE0},
  [pscustomobject]@{Name='CreateWindowExA';Dll='USER32.dll';IatOffset=0xF0},
  [pscustomobject]@{Name='ShowWindow';Dll='USER32.dll';IatOffset=0xF8},
  [pscustomobject]@{Name='UpdateWindow';Dll='USER32.dll';IatOffset=0x100},
  [pscustomobject]@{Name='PeekMessageA';Dll='USER32.dll';IatOffset=0x108},
  [pscustomobject]@{Name='TranslateMessage';Dll='USER32.dll';IatOffset=0x110},
  [pscustomobject]@{Name='DispatchMessageA';Dll='USER32.dll';IatOffset=0x118},
  [pscustomobject]@{Name='DestroyWindow';Dll='USER32.dll';IatOffset=0x120},
  [pscustomobject]@{Name='D3D11CreateDeviceAndSwapChain';Dll='D3D11.dll';IatOffset=0x130},
  [pscustomobject]@{Name='CreateDXGIFactory';Dll='DXGI.dll';IatOffset=0x140},
  [pscustomobject]@{Name='QueryPerformanceCounter';Dll='KERNEL32.dll';IatOffset=0x150},
  [pscustomobject]@{Name='QueryPerformanceFrequency';Dll='KERNEL32.dll';IatOffset=0x158},
  [pscustomobject]@{Name='IsWindow';Dll='USER32.dll';IatOffset=0x168},
  [pscustomobject]@{Name='GetProcessHeap';Dll='KERNEL32.dll';IatOffset=0x178},
  [pscustomobject]@{Name='HeapAlloc';Dll='KERNEL32.dll';IatOffset=0x180},
  [pscustomobject]@{Name='HeapFree';Dll='KERNEL32.dll';IatOffset=0x188},
  [pscustomobject]@{Name='GetCommandLineA';Dll='KERNEL32.dll';IatOffset=0x190},
  [pscustomobject]@{Name='RtlMoveMemory';Dll='KERNEL32.dll';IatOffset=0x198},
  [pscustomobject]@{Name='lstrlenA';Dll='KERNEL32.dll';IatOffset=0x1A0}
 )
 $result=[System.Collections.Generic.List[object]]::new()
 foreach($item in $specs){
  $result.Add([pscustomobject]@{
   Name=$item.Name;Dll=$item.Dll;IatOffset=[int]$item.IatOffset;CanonicalIatRva=[int](0x3000+[int]$item.IatOffset)
   CallingConvention='Microsoft-x64';ArgumentRegisters=@('RCX','RDX','R8','R9')
   ShadowSpaceBytes=32;StackAlignment=16;CallerStackCleanup=$true
  })
 }
 return $result.ToArray()
}
function New-IRReadOnlyPools {
 param([object[]]$Functions)
 $stringMap=[System.Collections.Generic.Dictionary[string,int]]::new([System.StringComparer]::Ordinal)
 $strings=[System.Collections.Generic.List[object]]::new()
 $data=[System.Collections.Generic.List[object]]::new()
 $hasPrint=$false
 foreach($function in $Functions){
  foreach($block in $function.Blocks){
   foreach($instruction in $block.Instructions){
    if($instruction.Op -ceq 'Print' -or ($instruction.Op -ceq 'RuntimeBuiltin' -and [string]$instruction.Metadata.Builtin -ceq 'Log')){$hasPrint=$true}
    if($instruction.Op -cne 'Const' -or [string]$instruction.Type -cne 'String'){continue}
    $value=[string]$instruction.Metadata.Constant
    if(-not $stringMap.ContainsKey($value)){
     $poolIndex=$strings.Count;$poolId=('str_{0:D4}' -f $poolIndex);$stringMap.Add($value,$poolIndex)
     $bytes=[System.Text.Encoding]::ASCII.GetBytes($value);$nulBytes=[byte[]]::new($bytes.Length+1)
     if($bytes.Length -gt 0){[System.Buffer]::BlockCopy($bytes,0,$nulBytes,0,$bytes.Length)}
     $literal=[pscustomobject]@{PoolId=$poolId;Value=$value;Encoding='ASCII';ByteLength=$nulBytes.Length;NullTerminated=$true}
     $strings.Add($literal)
     $data.Add([pscustomobject]@{PoolId=$poolId;Kind='StringLiteral';Value=$value;Encoding='ASCII';Bytes=$nulBytes;Offset=$null;OffsetPolicy='LinkerAssigned'})
    }
    $instruction.Metadata | Add-Member -NotePropertyName PoolId -NotePropertyValue ('str_{0:D4}' -f $stringMap[$value]) -Force
   }
  }
 }
 if($hasPrint){
  $newline=[System.Text.Encoding]::ASCII.GetBytes(([string][char]13+[string][char]10));$bytes=[byte[]]::new($newline.Length+1)
  [System.Buffer]::BlockCopy($newline,0,$bytes,0,$newline.Length)
  $data.Add([pscustomobject]@{PoolId='runtime.print_newline';Kind='PrintNewline';Value=([string][char]13+[string][char]10);Encoding='ASCII';Bytes=$bytes;Offset=$null;OffsetPolicy='LinkerAssigned'})
 }
 return [pscustomobject]@{StringLiterals=$strings.ToArray();ReadOnlyData=$data.ToArray()}
}
function ConvertTo-SharnouIR {
 $f=[System.Collections.Generic.List[object]]::new()
 $entry=New-IRFunction -Name '__entry' -Params @() -ReturnType 'Void' -Statements $script:MainStatements.ToArray() -IsEntry $true -Index -1
 Set-IRFunctionLayout -Function $entry -Context $script:MainContext
 $f.Add($entry)
 foreach($fn in ($script:Functions.Values|Sort-Object Index)){
  $irFunction=New-IRFunction -Name $fn.Name -Params @($fn.Parameters) -ReturnType $fn.ReturnType -Statements @($fn.BodyStatements) -Index $fn.Index
  Set-IRFunctionLayout -Function $irFunction -Context $fn.Context
  $f.Add($irFunction)
 }
 $structs=[System.Collections.Generic.List[object]]::new()
 foreach($s in ($script:StructTypes.Values|Sort-Object Name)){
  $fields=[System.Collections.Generic.List[object]]::new()
  foreach($e in ($s.Fields.GetEnumerator()|Sort-Object{$_.Value.Offset})){
   $fields.Add([pscustomobject]@{Name=$e.Key;Type=$e.Value.Type;Offset=$e.Value.Offset;Size=$e.Value.Size;Alignment=$e.Value.Alignment})
  }
  $structs.Add([pscustomobject]@{Name=$s.Name;Size=$s.Size;Alignment=$s.Alignment;Fields=$fields.ToArray()})
 }
 $pools=New-IRReadOnlyPools -Functions $f.ToArray()
 return [pscustomobject]@{
  IRKind='ModuleIR';Schema='SharnouIR.v2'
  Target=[pscustomobject]@{Architecture='AMD64';OperatingSystem='Windows';ObjectFormat='PE32+';CallingConvention='Microsoft-x64';PointerSize=8;Endianness='Little'}
  Functions=$f.ToArray()
  Structs=$structs.ToArray();StructLayouts=$structs.ToArray()
  StringLiterals=$pools.StringLiterals;ReadOnlyData=$pools.ReadOnlyData
  RuntimeImports=(Get-IRRuntimeImportTable)
 }
}
function Get-IRDump { param([object]$Module)
 $f=[System.Collections.Generic.List[object]]::new()
 foreach($fn in $Module.Functions){
  $bs=[System.Collections.Generic.List[object]]::new()
  foreach($b in $fn.Blocks){
   $t=$null
   if($null -ne $b.Terminator){$t=[pscustomobject]@{Op=$b.Terminator.Op;Target=$b.Terminator.Target;TrueTarget=$b.Terminator.TrueTarget;FalseTarget=$b.Terminator.FalseTarget;Condition=$b.Terminator.Condition;Operand=$b.Terminator.Operand}}
   $bs.Add([pscustomobject]@{IRKind='BasicBlockIR';Label=$b.Label;Instructions=@($b.Instructions);Terminator=$t})
  }
  # Re-materialize the hidden-result ABI descriptor from canonical function/module
  # metadata. This makes the serialized field explicit even if an earlier mutable
  # FunctionIR instance lost its transient NoteProperty during object projection.
  $hiddenResultSlot=$null
  if([bool]$fn.HasHiddenResultSlot){
   $hiddenInfo=Get-LanguageTypeInfo -Type ([string]$fn.ReturnType)
   if($null -eq $hiddenInfo){throw "IR dump cannot materialize hidden result layout for $($fn.Name): $($fn.ReturnType)."}
   $isStructReturn=(@($Module.StructLayouts|Where-Object{$_.Name -ceq [string]$fn.ReturnType}).Count -eq 1)
   $hiddenResultSlot=[pscustomobject]@{
    Kind=$(if($isStructReturn){'Sret'}else{'SliceResult'})
    Type=[string]$fn.ReturnType
    Size=[int]$hiddenInfo.Size
    Alignment=[int]$hiddenInfo.Alignment
    Slot=0
    SlotPosition=0x80
    FrameOffset=[int](0x80-[int]$fn.FrameSize)
    Passing='CallerProvidedPointer'
    AbiRegister='RCX'
   }
  }
  $f.Add([pscustomobject]@{
   IRKind='FunctionIR';Name=$fn.Name;ReturnType=$fn.ReturnType;EntryBlock=$fn.EntryBlock
   Parameters=@($fn.Parameters);LocalSlots=@($fn.LocalSlots);RegisterSlots=@($fn.RegisterSlots)
   FrameSize=$fn.FrameSize;HasSret=$fn.HasSret;HasHiddenResultSlot=$fn.HasHiddenResultSlot;HiddenResultSlot=$hiddenResultSlot
   BasicBlocks=$bs.ToArray();Blocks=$bs.ToArray();IsEntry=$fn.IsEntry;Index=$fn.Index
  })
 }
 return [pscustomobject]@{
  IRKind='ModuleIR';Schema=$Module.Schema;Target=$Module.Target;Functions=$f.ToArray()
  Structs=@($Module.Structs);StructLayouts=@($Module.StructLayouts)
  StringLiterals=@($Module.StringLiterals);ReadOnlyData=@($Module.ReadOnlyData)
  RuntimeImports=@($Module.RuntimeImports)
 }
}
function Test-IRMetaFlag { param([object]$Metadata,[string]$Name) $property=$Metadata.PSObject.Properties[$Name];return [bool]($null -ne $property -and $property.Value) }
function Test-IRAddressHasGuard {
 param([object]$Block,[object]$Address,[int]$BeforeIndex,[hashtable]$Definitions)
 if($null -eq $Address -or -not $Definitions.ContainsKey([string]$Address.Id)){return $false}
 $definition=$Definitions[[string]$Address.Id]
 if([string]$definition.Block -cne [string]$Block.Label){return $false}
 $definitionInstruction=$Block.Instructions[[int]$definition.Index]
 switch([string]$definitionInstruction.Op){
  'Alloca' {return $true}
  'FieldAddr' {
   $base=@($definitionInstruction.Operands)
   if($base.Count -ne 1){return $false}
   return (Test-IRAddressHasGuard -Block $Block -Address $base[0] -BeforeIndex ([int]$definition.Index) -Definitions $Definitions)
  }
  'IndexAddr' {return [bool]$definitionInstruction.Metadata.BoundsGuard}
  default {
   for($guardIndex=([int]$definition.Index+1);$guardIndex -lt $BeforeIndex;$guardIndex++){
    $candidate=$Block.Instructions[$guardIndex]
    if($candidate.Op -ceq 'NullCheck' -and @($candidate.Operands).Count -eq 1 -and $candidate.Operands[0].Id -ceq [string]$Address.Id){return $true}
   }
   return $false
  }
 }
}
function Verify-SharnouIR { param([object]$Module)
 if($null -eq $Module -or $Module.IRKind -cne 'ModuleIR' -or $Module.Schema -cne 'SharnouIR.v2'){throw 'SharnouIR verifier: invalid module schema.'}
 if($null -eq $Module.Target -or [string]$Module.Target.Architecture -cne 'AMD64' -or [string]$Module.Target.OperatingSystem -cne 'Windows' -or [string]$Module.Target.ObjectFormat -cne 'PE32+' -or [string]$Module.Target.CallingConvention -cne 'Microsoft-x64' -or [int]$Module.Target.PointerSize -ne 8 -or [string]$Module.Target.Endianness -cne 'Little'){throw 'SharnouIR verifier: unsupported or missing target ABI descriptor.'}
 if($null -eq $Module.StructLayouts -or $null -eq $Module.StringLiterals -or $null -eq $Module.ReadOnlyData -or $null -eq $Module.RuntimeImports){throw 'SharnouIR verifier: v2 module is missing a required self-contained data table.'}
 if(@($Module.StructLayouts).Count -ne @($Module.Structs).Count){throw 'SharnouIR verifier: StructLayouts and compatibility Structs tables differ in count.'}
 foreach($layout in @($Module.StructLayouts)){
  $canonical=@($Module.Structs|Where-Object{$_.Name -ceq [string]$layout.Name})
  if($canonical.Count -ne 1 -or [int]$canonical[0].Size -ne [int]$layout.Size -or [int]$canonical[0].Alignment -ne [int]$layout.Alignment){throw "SharnouIR verifier: StructLayouts header differs from Structs for $($layout.Name)."}
  if(@($layout.Fields).Count -ne @($canonical[0].Fields).Count){throw "SharnouIR verifier: StructLayouts field count differs for $($layout.Name)."}
  foreach($field in @($layout.Fields)){
   $canonicalField=@($canonical[0].Fields|Where-Object{$_.Name -ceq [string]$field.Name})
   if($canonicalField.Count -ne 1 -or [string]$canonicalField[0].Type -cne [string]$field.Type -or [int]$canonicalField[0].Offset -ne [int]$field.Offset -or [int]$canonicalField[0].Size -ne [int]$field.Size -or [int]$canonicalField[0].Alignment -ne [int]$field.Alignment){
    throw "SharnouIR verifier: StructLayouts field $($layout.Name).$($field.Name) differs from canonical struct layout."
   }
  }
 }
 $expectedImportTable=@(Get-IRRuntimeImportTable)
 if(@($Module.RuntimeImports).Count -ne $expectedImportTable.Count){throw 'SharnouIR verifier: runtime import descriptor set is incomplete.'}
 foreach($expectedImport in $expectedImportTable){$actualImport=@($Module.RuntimeImports|Where-Object{$_.Name -ceq $expectedImport.Name});if($actualImport.Count -ne 1 -or [string]$actualImport[0].Dll -cne [string]$expectedImport.Dll -or [int]$actualImport[0].IatOffset -ne [int]$expectedImport.IatOffset -or [int]$actualImport[0].CanonicalIatRva -ne [int]$expectedImport.CanonicalIatRva){throw "SharnouIR verifier: runtime import descriptor differs from canonical Win64 table for $($expectedImport.Name)."}}
 $importNames=[System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
 foreach($import in @($Module.RuntimeImports)){
  if([string]::IsNullOrWhiteSpace([string]$import.Name) -or -not $importNames.Add([string]$import.Name)){throw 'SharnouIR verifier: duplicate or empty runtime import descriptor.'}
  if([string]$import.CallingConvention -cne 'Microsoft-x64' -or [int]$import.CanonicalIatRva -ne (0x3000+[int]$import.IatOffset) -or [int]$import.ShadowSpaceBytes -ne 32 -or [int]$import.StackAlignment -ne 16 -or -not [bool]$import.CallerStackCleanup -or ($import.ArgumentRegisters -join ',') -cne 'RCX,RDX,R8,R9'){throw "SharnouIR verifier: invalid Win64 runtime import descriptor for $($import.Name)."}
 }
 $literalIds=[System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
 foreach($literal in @($Module.StringLiterals)){if([string]::IsNullOrWhiteSpace([string]$literal.PoolId) -or -not $literalIds.Add([string]$literal.PoolId) -or [string]$literal.Encoding -cne 'ASCII' -or -not [bool]$literal.NullTerminated){throw 'SharnouIR verifier: malformed string literal pool entry.'}}
 foreach($literal in @($Module.StringLiterals)){
  $matchingData=@($Module.ReadOnlyData|Where-Object{$_.PoolId -ceq [string]$literal.PoolId})
  $expectedBytes=[System.Text.Encoding]::ASCII.GetBytes([string]$literal.Value)
  if($matchingData.Count -ne 1 -or [string]$matchingData[0].Kind -cne 'StringLiteral' -or [string]$matchingData[0].Value -cne [string]$literal.Value -or [int]$literal.ByteLength -ne ($expectedBytes.Length+1) -or @($matchingData[0].Bytes).Count -ne ($expectedBytes.Length+1)){throw "SharnouIR verifier: string literal $($literal.PoolId) has no exact read-only-data payload."}
  for($byteIndex=0;$byteIndex -lt $expectedBytes.Length;$byteIndex++){if([int]$matchingData[0].Bytes[$byteIndex] -ne [int]$expectedBytes[$byteIndex]){throw "SharnouIR verifier: string literal byte payload mismatch for $($literal.PoolId)."}}
  if([int]$matchingData[0].Bytes[$expectedBytes.Length] -ne 0){throw "SharnouIR verifier: string literal $($literal.PoolId) is not NUL terminated."}
 }
 $iatOffsets=[System.Collections.Generic.HashSet[int]]::new()
 foreach($import in @($Module.RuntimeImports)){
  if(-not $iatOffsets.Add([int]$import.IatOffset) -or [int]$import.IatOffset -lt 0x70 -or ([int]$import.IatOffset%8) -ne 0 -or [string]::IsNullOrWhiteSpace([string]$import.Dll)){throw "SharnouIR verifier: overlapping or invalid IAT slot for $($import.Name)."}
 }
 $readOnlyIds=[System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
 foreach($dataItem in @($Module.ReadOnlyData)){
  if([string]::IsNullOrWhiteSpace([string]$dataItem.PoolId) -or -not $readOnlyIds.Add([string]$dataItem.PoolId) -or @($dataItem.Bytes).Count -lt 1){throw 'SharnouIR verifier: malformed or duplicate read-only-data pool entry.'}
  foreach($value in @($dataItem.Bytes)){if([int]$value -lt 0 -or [int]$value -gt 255){throw 'SharnouIR verifier: read-only-data byte is out of range.'}}
  if([string]$dataItem.Kind -ceq 'PrintNewline'){
   $newlineBytes=[byte[]]@(13,10,0)
   if(@($dataItem.Bytes).Count -ne 3 -or [int]$dataItem.Bytes[0] -ne 13 -or [int]$dataItem.Bytes[1] -ne 10 -or [int]$dataItem.Bytes[2] -ne 0){throw 'SharnouIR verifier: runtime print newline payload must be CRLF plus NUL.'}
  }
 }
 $fns=@($Module.Functions);if($fns.Count -eq 0){throw 'SharnouIR verifier: module has no functions.'};$sigs=@{};foreach($fn in $fns){$sigs[[string]$fn.Name]=$fn}
 foreach($fn in $fns){
  if([int]$fn.FrameSize -lt 0x1000 -or ([int]$fn.FrameSize%16) -ne 0 -or $null -eq $fn.RegisterSlots -or $null -eq $fn.LocalSlots -or $null -eq $fn.Parameters){throw "SharnouIR verifier: function $($fn.Name) is missing frame/register/parameter layout metadata."}
  $isStructReturn=(@($Module.StructLayouts|Where-Object{$_.Name -ceq [string]$fn.ReturnType}).Count -eq 1)
  $isSliceReturn=([string]$fn.ReturnType -match '^Slice<.+>$')
  $expectsHidden=[bool]($isStructReturn -or $isSliceReturn)
  if([bool]$fn.HasSret -ne [bool]$isStructReturn -or [bool]$fn.HasHiddenResultSlot -ne $expectsHidden){throw "SharnouIR verifier: return ABI flags disagree with $($fn.ReturnType) in $($fn.Name)."}
  if($expectsHidden){
   $hiddenInfo=Get-LanguageTypeInfo -Type ([string]$fn.ReturnType)
   $hiddenKind=if($isStructReturn){'Sret'}else{'SliceResult'}
   if($null -eq $hiddenInfo -or $null -eq $fn.HiddenResultSlot -or [int]$fn.HiddenResultSlot.Slot -ne 0 -or [int]$fn.HiddenResultSlot.SlotPosition -ne 0x80 -or [int]$fn.HiddenResultSlot.FrameOffset -ne (0x80-[int]$fn.FrameSize) -or [string]$fn.HiddenResultSlot.Type -cne [string]$fn.ReturnType -or [string]$fn.HiddenResultSlot.Passing -cne 'CallerProvidedPointer' -or [string]$fn.HiddenResultSlot.AbiRegister -cne 'RCX' -or [string]$fn.HiddenResultSlot.Kind -cne $hiddenKind -or [int]$fn.HiddenResultSlot.Size -ne [int]$hiddenInfo.Size -or [int]$fn.HiddenResultSlot.Alignment -ne [int]$hiddenInfo.Alignment){throw "SharnouIR verifier: invalid hidden return slot in $($fn.Name)."}
  }elseif($null -ne $fn.HiddenResultSlot){throw "SharnouIR verifier: unexpected hidden result slot in $($fn.Name)."}

  $registerLayout=@{};foreach($slot in @($fn.RegisterSlots)){if([string]::IsNullOrWhiteSpace([string]$slot.Id) -or $registerLayout.ContainsKey([string]$slot.Id) -or [string]$slot.Type -eq '' -or [int]$slot.SlotPosition -lt 0x80 -or [int]$slot.FrameOffset -ge 0 -or ([int]$slot.SlotPosition-[int]$fn.FrameSize) -ne [int]$slot.FrameOffset){throw "SharnouIR verifier: invalid or duplicate register frame slot in $($fn.Name)."};$registerLayout[[string]$slot.Id]=$slot}
  foreach($local in @($fn.LocalSlots)){if([int]$local.Size -lt 1 -or [int]$local.Alignment -lt 1 -or [int]$local.Units -lt 1 -or [int]$local.SlotPosition -lt 0x80 -or [int]$local.FrameOffset -ge 0 -or ([int]$local.SlotPosition-[int]$fn.FrameSize) -ne [int]$local.FrameOffset){throw "SharnouIR verifier: invalid local frame layout for $($local.Name)."}}
  $localLayout=@{}
  foreach($local in @($fn.LocalSlots)){
   if([int]$local.Size -lt 1 -or [int]$local.Alignment -lt 1 -or [int]$local.Units -lt 1 -or [int]$local.Slot -lt 0 -or [int]$local.SlotPosition -ne (0x80+([int]$local.Slot*16)) -or [int]$local.FrameOffset -ge 0 -or ([int]$local.SlotPosition-[int]$fn.FrameSize) -ne [int]$local.FrameOffset){throw "SharnouIR verifier: invalid local frame layout for $($local.Name)."}
   if($localLayout.ContainsKey([string]$local.Slot)){throw "SharnouIR verifier: duplicate local slot in $($fn.Name)."}
   $localLayout[[string]$local.Slot]=$local
  }
  $abiRegisters=@('RCX','RDX','R8','R9')
  for($parameterIndex=0;$parameterIndex -lt @($fn.Parameters).Count;$parameterIndex++){
   $parameter=$fn.Parameters[$parameterIndex]
   $abiIndex=$parameterIndex+[int]$(if($fn.HasHiddenResultSlot){1}else{0})
   $expectedRegister=$null;$expectedStack=$null
   if($abiIndex -lt 4){$expectedRegister=$abiRegisters[$abiIndex]}else{$expectedStack=0x30+(($abiIndex-4)*8)}
   $registerMatches=if($null -eq $expectedRegister){$null -eq $parameter.Register}else{[string]$parameter.Register -ceq [string]$expectedRegister}
   $stackMatches=if($null -eq $expectedStack){$null -eq $parameter.StackOffset}else{($null -ne $parameter.StackOffset -and [int]$parameter.StackOffset -eq [int]$expectedStack)}
   $slotKey=[string]$parameter.Slot
   if([int]$parameter.Index -ne $parameterIndex -or [int]$parameter.AbiIndex -ne $abiIndex -or -not $registerMatches -or -not $stackMatches -or -not $localLayout.ContainsKey($slotKey) -or -not [bool]$localLayout[$slotKey].IsParameter -or [string]$localLayout[$slotKey].Name -cne [string]$parameter.Name -or [string]$localLayout[$slotKey].Type -cne [string]$parameter.Type -or [int]$parameter.FrameSlotPosition -ne (0x80+([int]$parameter.Slot*16)) -or [int]$parameter.FrameOffset -ne ([int]$parameter.FrameSlotPosition-[int]$fn.FrameSize)){
    throw "SharnouIR verifier: inconsistent Win64 ABI/frame mapping for parameter $($parameter.Name) in $($fn.Name)."
   }
   $isIndirectParameter=[bool]((Test-StructType -Type ([string]$parameter.Type)) -or (Test-DescriptorType -Type ([string]$parameter.Type)))
   if([bool]$parameter.Indirect -ne $isIndirectParameter){throw "SharnouIR verifier: indirect parameter flag mismatch for $($parameter.Name)."}
  }
  $basicBlocksProperty=$fn.PSObject.Properties['BasicBlocks'];$legacyBlocksProperty=$fn.PSObject.Properties['Blocks']
  if($null -eq $basicBlocksProperty -or $null -eq $legacyBlocksProperty){throw "SharnouIR verifier: function $($fn.Name) must provide canonical BasicBlocks and compatibility Blocks tables."}
  $blocks=@($fn.BasicBlocks);$legacyBlocks=@($fn.Blocks)
  if($blocks.Count -eq 0 -or $legacyBlocks.Count -ne $blocks.Count){throw "SharnouIR verifier: function $($fn.Name) has empty or divergent block tables."}
  $canonicalBlocksJson=ConvertTo-Json -InputObject @($fn.BasicBlocks) -Depth 80 -Compress
  $compatibilityBlocksJson=ConvertTo-Json -InputObject @($fn.Blocks) -Depth 80 -Compress
  if($canonicalBlocksJson -cne $compatibilityBlocksJson){throw "SharnouIR verifier: BasicBlocks differs from the compatibility Blocks view in $($fn.Name); refusing to verify a different selector input."}
  $by=@{};$pred=@{}
  foreach($b in $blocks){if([string]::IsNullOrWhiteSpace([string]$b.Label) -or $by.ContainsKey([string]$b.Label)){throw "SharnouIR verifier: empty or duplicate block label in $($fn.Name)."};$by[[string]$b.Label]=$b;$pred[[string]$b.Label]=[System.Collections.Generic.List[string]]::new()}
  if($fn.EntryBlock -cne 'entry' -or -not $by.ContainsKey('entry')){throw "SharnouIR verifier: invalid entry block in $($fn.Name)."}
  foreach($b in $blocks){$t=$b.Terminator;if($null -eq $t -or $t.Op -notin @('Br','CondBr','Ret')){throw "SharnouIR verifier: block $($b.Label) needs exactly one Br/CondBr/Ret terminator."};if(@($b.Instructions|Where-Object{$_.Op -in @('Br','CondBr','Ret')}).Count){throw "SharnouIR verifier: terminator opcode in instruction list $($b.Label)."};if($t.Op -eq 'Br'){if(-not $by.ContainsKey([string]$t.Target)){throw "SharnouIR verifier: unresolved branch target $($t.Target)."};$pred[[string]$t.Target].Add([string]$b.Label)};if($t.Op -eq 'CondBr'){if(-not $by.ContainsKey([string]$t.TrueTarget) -or -not $by.ContainsKey([string]$t.FalseTarget)){throw 'SharnouIR verifier: unresolved conditional branch target.'};$pred[[string]$t.TrueTarget].Add([string]$b.Label);$pred[[string]$t.FalseTarget].Add([string]$b.Label)}}
  $defs=@{};foreach($b in $blocks){$ix=0;foreach($i in $b.Instructions){if($null -ne $i.Result){$id=[string]$i.Result;if($id -eq '' -or $defs.ContainsKey($id)){throw "SharnouIR verifier: virtual register '$id' multiply defined."};$defs[$id]=[pscustomobject]@{Type=[string]$i.Type;Block=[string]$b.Label;Index=$ix}};$ix++}}
  if($registerLayout.Count -ne $defs.Count){throw "SharnouIR verifier: register-slot table does not cover every definition in $($fn.Name)."}
  foreach($id in $defs.Keys){if(-not $registerLayout.ContainsKey([string]$id) -or $registerLayout[[string]$id].Type -cne $defs[$id].Type){throw "SharnouIR verifier: register-slot type/coverage mismatch for $id."}}
  $all=[System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal);foreach($l in $by.Keys){$null=$all.Add($l)}
  $dom=@{};foreach($l in $by.Keys){if($l -eq 'entry'){$dom[$l]=[System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal);$null=$dom[$l].Add($l)}else{$dom[$l]=[System.Collections.Generic.HashSet[string]]::new($all,[System.StringComparer]::Ordinal)}}
  $change=$true;$pass=0;while($change -and $pass -lt ($blocks.Count*$blocks.Count+1)){$change=$false;$pass++;foreach($l in $by.Keys){if($l -eq 'entry'){continue};$predItems=@($pred[$l]);if($predItems.Count -eq 0){$d=[System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)}else{$d=[System.Collections.Generic.HashSet[string]]::new($dom[$predItems[0]],[System.StringComparer]::Ordinal);for($k=1;$k -lt $predItems.Count;$k++){$d.IntersectWith($dom[$predItems[$k]])}};$null=$d.Add($l);if(-not $d.SetEquals($dom[$l])){$dom[$l]=$d;$change=$true}}}
  foreach($b in $blocks){
   $ix=0
   foreach($i in $b.Instructions){
     $op=[string]$i.Op;$a=@($i.Operands);$m=$i.Metadata;$allow=@('Const','Param','Alloca','Load','Store','Phi','Add','Subtract','Multiply','Divide','Compare','ToBoolean','CheckedCast','TruncCast','FieldAddr','IndexAddr','NullCheck','BoundsCheck','CallDirect','CallSRet','RuntimeBuiltin','StringRangeCheck','Not','Negate','ArrayAlloc','SliceMake','Len','AggregateInit','StringConcat','Substring','Print','StringIndex')
    if($op -notin $allow){throw "SharnouIR verifier: unknown opcode '$op'."}
     if($op -eq 'Phi'){
      $incoming=@($m.IncomingBlocks);$predLabels=@($pred[$b.Label])
      if($a.Count -eq 0 -or $incoming.Count -ne $a.Count -or $ix -ne 0){throw 'IR Phi must be first and have one incoming value per predecessor.'}
      if(@($incoming|Select-Object -Unique).Count -ne $incoming.Count -or $predLabels.Count -ne $incoming.Count){throw 'IR Phi predecessor set is incomplete or duplicated.'}
      for($pi=0;$pi -lt $a.Count;$pi++){$v=$a[$pi];$src=[string]$incoming[$pi];if($null -eq $v -or $v.Kind -cne 'Reg' -or -not $defs.ContainsKey([string]$v.Id) -or -not ($predLabels -contains $src)){throw 'IR Phi has undefined value or non-predecessor incoming block.'};$d=$defs[[string]$v.Id];if($v.Type -cne $d.Type -or $v.Type -cne $i.Type){throw 'IR Phi incoming type mismatch.'};if($d.Block -eq $src){if($d.Index -ge @($by[$src].Instructions).Count){throw 'IR Phi incoming value is defined after its predecessor terminator.'}}elseif(-not $dom[$src].Contains($d.Block)){throw "IR Phi value $($v.Id) does not dominate predecessor $src."}}
     }else{
      foreach($v in $a){if($null -eq $v -or $v.Kind -cne 'Reg' -or -not $defs.ContainsKey([string]$v.Id)){throw "SharnouIR verifier: undefined or invalid value operand in $op."};$d=$defs[[string]$v.Id];if($v.Type -cne $d.Type){throw "SharnouIR verifier: operand type differs from register definition in $op."};if($d.Block -eq $b.Label){if($d.Index -ge $ix){throw "SharnouIR verifier: register $($v.Id) used before definition."}}elseif(-not $dom[$b.Label].Contains($d.Block)){throw "SharnouIR verifier: definition $($v.Id) does not dominate use."}}
     }
    $pm=[regex]::Match([string]$(if($a.Count){$a[0].Type}else{''}),'^Ptr<(.+)>$');$pt='';if($pm.Success){$pt=$pm.Groups[1].Value}
    switch($op){
      'Const' {
       if($a.Count -ne 0){throw 'IR Const must not have operands.'}
       if($i.Type -ceq 'Boolean'){
        if($m.Constant -isnot [bool]){throw 'IR Boolean constant must retain a JSON Boolean value.'}
       }elseif($i.Type -ceq 'Null'){
        if([string]$m.Constant -cne '0'){throw 'IR Null constant must be the canonical zero value.'}
       }elseif($i.Type -ceq 'String'){
        if([string]::IsNullOrWhiteSpace([string]$m.PoolId)){throw 'IR String constant is missing its read-only pool identifier.'}
       }elseif([regex]::IsMatch([string]$i.Type,'^Ptr<.+>\z')){
        # Typed null pointers are valid zero-valued pointer constants; reject all non-zero literals.
        if([string]$m.Constant -cne '0'){throw 'IR typed pointer constant must be the canonical null value 0.'}
       }else{
        $constantInfo=Get-PrimitiveTypeInfo -Type ([string]$i.Type)
        if($null -eq $constantInfo -or -not [bool]$constantInfo.Numeric){throw "IR Const type $($i.Type) is not a supported scalar constant type."}
        try{$constantValue=[System.Numerics.BigInteger]::Parse([string]$m.Constant,[System.Globalization.NumberStyles]::Integer,[System.Globalization.CultureInfo]::InvariantCulture)}catch{throw "IR $($i.Type) constant is not a canonical integer."}
        $two=[System.Numerics.BigInteger]::Parse('2',[Globalization.CultureInfo]::InvariantCulture)
        $power=[System.Numerics.BigInteger]::Pow($two,[int]$constantInfo.Size*8)
        if([bool]$constantInfo.Signed){$half=[System.Numerics.BigInteger]::Divide($power,$two);$minimum=[System.Numerics.BigInteger]::Negate($half);$maximum=$half-[System.Numerics.BigInteger]::One}
        else{$minimum=[System.Numerics.BigInteger]::Zero;$maximum=$power-[System.Numerics.BigInteger]::One}
        if($constantValue -lt $minimum -or $constantValue -gt $maximum){throw "IR $($i.Type) constant is outside [$minimum,$maximum]."}
       }
      }

      'Alloca' {if($i.Type -cne ("Ptr<{0}>" -f $m.StorageType)){throw 'IR Alloca storage type mismatch.'}}
      'Phi' {if($ix -ne 0 -or $a.Count -eq 0 -or $i.Type -eq 'Void'){throw 'IR Phi shape/type invalid.'}}
      'Load' {if($a.Count -ne 1 -or $pt -cne [string]$i.Type){throw 'IR Load must read T through Ptr<T>.'};if((Test-IRMetaFlag -Metadata $m -Name 'Dereference')){$guard=$false;for($g=0;$g -lt $ix;$g++){$prior=$b.Instructions[$g];if($prior.Op -eq 'NullCheck' -and @($prior.Operands).Count -eq 1 -and $prior.Operands[0].Id -ceq $a[0].Id){$guard=$true}};if(-not $guard){throw 'IR pointer Load is missing matching NullCheck.'}};if((Test-IRMetaFlag -Metadata $m -Name 'IndexedRead')){$d=$defs[[string]$a[0].Id];$addr=$by[$d.Block].Instructions[$d.Index];if($addr.Op -cne 'IndexAddr' -or -not $addr.Metadata.BoundsGuard){throw 'IR indexed Load is not guarded by IndexAddr.'}}}
     'Store' {$p2=[regex]::Match([string]$(if($a.Count){$a[0].Type}else{''}),'^Ptr<(.+)>$');if($a.Count -ne 2 -or -not $p2.Success -or $p2.Groups[1].Value -cne [string]$a[1].Type){throw ("IR Store pointee/value types mismatch: operand-count={0}, pointer-type=[{1}], value-type=[{2}], pointer-pointee=[{3}]." -f $a.Count,$(if($a.Count){$a[0].Type}else{''}),$(if($a.Count -gt 1){$a[1].Type}else{''}),$p2.Groups[1].Value)};if(Test-IRMetaFlag -Metadata $m -Name 'PointeeStore'){if(-not (Test-IRAddressHasGuard -Block $b -Address $a[0] -BeforeIndex $ix -Definitions $defs)){throw 'IR pointer Store is missing a dominating NullCheck for its dereference address.'};if(-not (Test-IRMetaFlag -Metadata $m -Name 'Guarded')){throw 'IR pointer Store missing guard metadata.'}};if((Test-IRMetaFlag -Metadata $m -Name 'IndexedWrite') -and -not ($m.BoundsGuard -and $m.NullGuard)){throw 'IR indexed Store missing bounds metadata.'}}
     {$_ -in @('Add','Subtract','Multiply','Divide')} {if($a.Count -ne 2 -or $a[0].Type -cne $a[1].Type -or $a[0].Type -cne $i.Type){throw ("IR {0} operand/result mismatch: count={1}, lhs=[{2}], rhs=[{3}], result=[{4}]." -f $op,$a.Count,$(if($a.Count){$a[0].Type}else{''}),$(if($a.Count -gt 1){$a[1].Type}else{''}),$i.Type)};if($op -like 'Logical*' -and $i.Type -cne 'Boolean'){throw 'IR logical op must be Boolean.'}}
     'Compare' {if($a.Count -ne 2 -or $a[0].Type -cne $a[1].Type -or $i.Type -cne 'Boolean'){throw 'IR Compare type mismatch.'}}
     'ToBoolean' {if($a.Count -ne 1 -or $i.Type -cne 'Boolean'){throw 'IR ToBoolean signature mismatch.'}}
     'Not' {if($a.Count -ne 1 -or $a[0].Type -cne 'Boolean' -or $i.Type -cne 'Boolean'){throw 'IR Not must use Boolean.'}}
     'Negate' {if($a.Count -ne 1 -or $a[0].Type -cne $i.Type){throw 'IR Negate type mismatch.'}}
     {$_ -in @('CheckedCast','TruncCast')} {if($a.Count -ne 1 -or -not (Test-NumericType -Type $a[0].Type) -or -not (Test-NumericType -Type $i.Type)){throw 'IR cast requires numeric source and destination.'}}
     'NullCheck' {if($a.Count -ne 1 -or $a[0].Type -notmatch '^Ptr<.+>$' -or $m.Guard -cne 'Null'){throw 'IR NullCheck type/guard invalid.'}}
      'BoundsCheck' {if($a.Count -lt 2 -or $a.Count -gt 3 -or $m.Guard -cne 'Bounds'){throw 'IR BoundsCheck guard invalid.'};if($a[0].Type -notmatch '^(Array|Slice)<.+>$' -and $a[0].Type -cne 'String'){throw 'IR BoundsCheck container is not indexable.'};if(-not (Test-NumericType -Type $a[1].Type) -or ($a.Count -eq 3 -and -not (Test-NumericType -Type $a[2].Type))){throw 'IR BoundsCheck indices must be numeric.'}}
      'IndexAddr' {$cm=[regex]::Match([string]$(if($a.Count){$a[0].Type}else{''}),'^(Array|Slice)<(.+)>$');if($a.Count -ne 2 -or -not $cm.Success -or $i.Type -cne ("Ptr<{0}>" -f $m.ElementType) -or -not ($m.BoundsGuard -and $m.NullGuard)){throw 'IR IndexAddr type/bounds invalid.'};$guard=$false;for($g=0;$g -lt $ix;$g++){$prior=$b.Instructions[$g];if($prior.Op -eq 'BoundsCheck' -and @($prior.Operands).Count -ge 2 -and $prior.Operands[0].Id -ceq $a[0].Id -and $prior.Operands[1].Id -ceq $a[1].Id){$guard=$true}};if(-not $guard){throw 'IR IndexAddr is missing matching BoundsCheck.'}}
     'FieldAddr' {$sm=[regex]::Match([string]$a[0].Type,'^Ptr<(.+)>$');$st=@($Module.Structs|Where-Object{$_.Name -ceq $m.StructType}|Select-Object -First 1);if($a.Count -ne 1 -or -not $sm.Success -or $sm.Groups[1].Value -cne $m.StructType -or $st.Count -ne 1){throw 'IR FieldAddr base struct invalid.'};$field=@($st[0].Fields|Where-Object{$_.Name -ceq $m.FieldName}|Select-Object -First 1);if($field.Count -ne 1 -or [int]$field[0].Offset -ne [int]$m.Offset -or $field[0].Type -cne $m.FieldType -or $i.Type -cne ("Ptr<{0}>" -f $m.FieldType)){throw 'IR FieldAddr differs from struct registry offset/type.'}}
      {$_ -in @('CallDirect','CallSRet')} {
       if($a.Count -ne @($m.ParameterTypes).Count){throw "IR $op argument count mismatch."}
       if($i.Type -cne $m.ReturnType){throw "IR $op result signature mismatch."}
       if([bool]$m.Intrinsic){throw 'IR intrinsic calls must use the typed RuntimeBuiltin opcode.'}
       if(-not $sigs.ContainsKey([string]$m.Callee)){throw 'IR call target missing from module.'}
       $target=$sigs[[string]$m.Callee];$expected=@($target.Parameters|ForEach-Object{$_.Type})
       if($expected.Count -ne $a.Count -or $target.ReturnType -cne $m.ReturnType){throw 'IR call metadata differs from declared function signature.'}
       $byRef=@($m.ByRefParameterIndices)
       for($j=0;$j -lt $a.Count;$j++){
        $expectsByRef=Test-StructType -Type ([string]$expected[$j])
        if([bool]$expectsByRef -ne [bool]($j -in $byRef)){throw "IR call argument $j has an incomplete struct by-reference contract."}
        if($expected[$j] -cne $a[$j].Type -and -not ($j -in $byRef -and $a[$j].Type -ceq ("Ptr<{0}>" -f $expected[$j]))){throw "IR call argument $j differs from declared parameter/reference type."}
        if($j -in $byRef -and -not (Test-StructType -Type ([string]$expected[$j]))){throw "IR call by-reference argument $j must target a struct parameter."}
       }
       foreach($j in $byRef){if([int]$j -lt 0 -or [int]$j -ge $a.Count -or $a[[int]$j].Type -cne ("Ptr<{0}>" -f $expected[[int]$j])){throw "IR call by-reference index $j has no matching typed pointer operand."}}
       $needsHidden=(Test-StructType -Type ([string]$i.Type)) -or (Test-SliceType -Type ([string]$i.Type))
       if(($op -ceq 'CallSRet') -ne [bool]$needsHidden){throw "IR call opcode $op does not match hidden-result ABI for $($i.Type)."}
       if($op -ceq 'CallSRet' -and $needsHidden -and $null -eq (Get-LanguageTypeInfo -Type ([string]$i.Type))){throw 'IR hidden result type is not registered.'}
      }
      'RuntimeBuiltin' {
       $spec=Get-IRBuiltinSpec -Builtin ([string]$m.Builtin)
       if($null -eq $spec -or [string]$m.Callee -cne [string]$spec.Name -or [string]$m.ReturnType -cne [string]$spec.ReturnType -or $i.Type -cne [string]$spec.ReturnType -or -not [bool]$m.Intrinsic -or [string]$m.CallingConvention -cne 'Win64RuntimeBuiltin'){throw 'IR RuntimeBuiltin identity/return/calling-convention mismatch.'}
       if($a.Count -ne @($spec.ParameterTypes).Count -or $a.Count -ne @($m.ParameterTypes).Count){throw 'IR RuntimeBuiltin argument count mismatch.'}
       for($j=0;$j -lt $a.Count;$j++){if([string]$a[$j].Type -cne [string]$spec.ParameterTypes[$j] -or [string]$m.ParameterTypes[$j] -cne [string]$spec.ParameterTypes[$j]){throw "IR RuntimeBuiltin argument $j type mismatch."}}
       $expectedNames=@($spec.RuntimeImports|Sort-Object);$actualNames=@($m.RuntimeImports|Sort-Object)
       if(($expectedNames -join ',') -cne ($actualNames -join ',')){throw 'IR RuntimeBuiltin import closure mismatch.'}
       foreach($api in $expectedNames){if(-not $importNames.Contains([string]$api)){throw "IR RuntimeBuiltin requires absent import $api."}}
      }
      'StringRangeCheck' {if($a.Count -ne 3 -or [string]$a[0].Type -cne 'String' -or -not (Test-NumericType -Type ([string]$a[1].Type)) -or -not (Test-NumericType -Type ([string]$a[2].Type)) -or [string]$m.Guard -cne 'Bounds' -or [string]$m.Operation -cne 'Substring' -or $null -ne $i.Result){throw 'IR StringRangeCheck signature invalid.'}}
     'ArrayAlloc' {$arrayType=[regex]::Match([string]$i.Type,'^Array<(.+)>$');$elementInfo=Get-LanguageTypeInfo -Type ([string]$m.ElementType);if($a.Count -ne 1 -or -not $arrayType.Success -or [string]$m.ElementType -cne [string]$arrayType.Groups[1].Value -or $null -eq $elementInfo -or [int]$elementInfo.Size -lt 1){throw 'IR ArrayAlloc element type/layout mismatch.'}}
      'SliceMake' {if($a.Count -ne 3 -or $i.Type -notmatch '^Slice<.+>$' -or -not $m.BoundsGuard){throw 'IR SliceMake missing bounds metadata.'};$guard=$false;for($g=0;$g -lt $ix;$g++){$prior=$b.Instructions[$g];if($prior.Op -eq 'BoundsCheck' -and @($prior.Operands).Count -eq 3 -and $prior.Operands[0].Id -ceq $a[0].Id -and $prior.Operands[1].Id -ceq $a[1].Id -and $prior.Operands[2].Id -ceq $a[2].Id){$guard=$true}};if(-not $guard){throw 'IR SliceMake is missing matching BoundsCheck.'}}
      'Len' {if($a.Count -ne 1 -or $i.Type -cne 'Integer' -or ($a[0].Type -cne 'String' -and $a[0].Type -notmatch '^(Array|Slice)<.+>$')){throw 'IR Len signature invalid.'}}
     'AggregateInit' {if(@($Module.Structs|Where-Object{$_.Name -ceq [string]$i.Type}).Count -ne 1){throw 'IR AggregateInit target is not a registered struct.'}}
     'StringConcat' {if($a.Count -ne 2 -or $a[0].Type -cne 'String' -or $a[1].Type -cne 'String' -or $i.Type -cne 'String'){throw 'IR StringConcat type mismatch.'}}
      'Substring' {if($a.Count -ne 3 -or $a[0].Type -cne 'String' -or -not (Test-NumericType -Type ([string]$a[1].Type)) -or -not (Test-NumericType -Type ([string]$a[2].Type)) -or $i.Type -cne 'String' -or -not [bool]$m.BoundsGuard){throw 'IR Substring type/bounds metadata mismatch.'};$guard=$false;for($g=0;$g -lt $ix;$g++){$prior=$b.Instructions[$g];if($prior.Op -ceq 'StringRangeCheck' -and @($prior.Operands).Count -eq 3 -and $prior.Operands[0].Id -ceq $a[0].Id -and $prior.Operands[1].Id -ceq $a[1].Id -and $prior.Operands[2].Id -ceq $a[2].Id){$guard=$true}};if(-not $guard){throw 'IR Substring is missing a matching StringRangeCheck.'}}
      'StringIndex' {if($a.Count -ne 2 -or $a[0].Type -cne 'String' -or $i.Type -cne 'UInt8' -or -not $m.BoundsGuard){throw 'IR StringIndex needs bounds metadata.'};$guard=$false;for($g=0;$g -lt $ix;$g++){$prior=$b.Instructions[$g];if($prior.Op -eq 'BoundsCheck' -and @($prior.Operands).Count -ge 2 -and $prior.Operands[0].Id -ceq $a[0].Id -and $prior.Operands[1].Id -ceq $a[1].Id){$guard=$true}};if(-not $guard){throw 'IR StringIndex is missing matching BoundsCheck.'}}
     'Print' {if($a.Count -ne 1 -or $a[0].Type -cne $m.ValueType -or ($a[0].Type -cne 'String' -and $null -eq (Get-PrimitiveTypeInfo -Type ([string]$a[0].Type)))){throw 'IR Print value type mismatch.'}}
    }
    $ix++
   }
   $t=$b.Terminator
   if($t.Op -eq 'CondBr'){$v=$t.Condition;if($null -eq $v -or -not $defs.ContainsKey([string]$v.Id) -or $v.Type -cne 'Boolean' -or $defs[[string]$v.Id].Type -cne 'Boolean'){throw 'IR CondBr condition must be Boolean or normalized 0/1.'};$d=$defs[[string]$v.Id];if($d.Block -eq $b.Label){if($d.Index -ge @($b.Instructions).Count){throw 'IR CondBr value defined after terminator.'}}elseif(-not $dom[$b.Label].Contains($d.Block)){throw 'IR CondBr condition is not dominated.'}}
   if($t.Op -eq 'Ret'){if($fn.ReturnType -eq 'Void'){if($null -ne $t.Operand){throw 'Void IR Ret has a value.'}}else{$v=$t.Operand;if($null -eq $v -or -not $defs.ContainsKey([string]$v.Id) -or $v.Type -cne $fn.ReturnType -or $defs[[string]$v.Id].Type -cne $fn.ReturnType){throw "IR Ret type must equal $($fn.ReturnType)."};$d=$defs[[string]$v.Id];if($d.Block -eq $b.Label){if($d.Index -ge @($b.Instructions).Count){throw 'IR Ret value defined after terminator.'}}elseif(-not $dom[$b.Label].Contains($d.Block)){throw 'IR Ret value definition does not dominate return.'}}}
  }
 }
 return $true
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
    if($script:IRCompileMode -and $null -ne $script:IRRuntimeImportByName){
     $matching=@($script:IRRuntimeImportByName.Values|Where-Object{[int]$_.CanonicalIatRva -eq [int]$TargetRva})
     if($matching.Count -ne 1){throw ("Native IR selector referenced unresolved Win64 import RVA 0x{0:X4}." -f $TargetRva)}
    }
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
function Emit-Win64CallIat {
    param([UInt32] $TargetRva, [object[]] $StackArguments = @())
    if ($StackArguments.Count -gt 12) { throw "Windows x64 IAT calls support at most 12 stack arguments; received $($StackArguments.Count)." }
    # Reserve shadow space plus all stack arguments, rounded to 16 bytes.
    $callFrameSize = Align-Up -Value (0x20 + ($StackArguments.Count * 8)) -Alignment 0x10
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x81, 0xEC))
    Emit-I32 -Value $callFrameSize
    for ($i = 0; $i -lt $StackArguments.Count; $i++) {
        $argument = $StackArguments[$i]
        switch ([string]$argument.Kind) {
            'Immediate' {
                Emit-Bytes -Bytes ([byte[]]@(0x48, 0xB8))
                Emit-Bytes -Bytes ([BitConverter]::GetBytes([Int64]$argument.Value))
            }
            'FrameAddress' { Emit-LeaRaxFrame -SlotPosition ([int]$argument.SlotPosition) }
            'FrameQword' { Emit-LoadRaxFrame -SlotPosition ([int]$argument.SlotPosition) }
            'FrameDword' { Emit-LoadEaxFrame -SlotPosition ([int]$argument.SlotPosition) }
            'DataAddress' { Emit-DataAddress -DataItem $argument.DataItem }
            'CodeAddress' { Emit-LeaRaxCodeLabel -Label ([string]$argument.Label) }
            default { throw "Unsupported Windows x64 stack-argument descriptor kind: '$($argument.Kind)'." }
        }
        Emit-StackArgumentRax -Offset (0x20 + ($i * 8))
    }
    Emit-CallIat -TargetRva $TargetRva
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x81, 0xC4))
    Emit-I32 -Value $callFrameSize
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
    $disp = [long]$SlotPosition - [long]$script:ActiveContext.FrameSize
    if ($disp -ge 0 -or $disp -lt [int]::MinValue) { throw "Invalid stack-frame slot position: $SlotPosition" }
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
function Emit-LoadRdxFrame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8B, 0x95)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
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
    $irSpillBytes=0
    if($script:IRCompileMode -and $null -ne $script:IRCurrentFunction){
        $irSpillBytes=[int]$script:IRTempSpillCount*16
    }
    return [int](0x80 + ([int]$script:ActiveContext.SlotCount * 16) + $irSpillBytes + ($Depth * 16))
}
function Emit-CreateFileForPath {
    param([int] $PathSlot)
    Emit-LoadRaxFrame -SlotPosition $PathSlot
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC1)) # RCX = path
    Emit-Bytes -Bytes ([byte[]]@(0xBA, 0x00, 0x00, 0x00, 0x80)) # GENERIC_READ
    Emit-Bytes -Bytes ([byte[]]@(0x41, 0xB8, 0x01, 0x00, 0x00, 0x00)) # FILE_SHARE_READ
    Emit-Bytes -Bytes ([byte[]]@(0x45, 0x33, 0xC9)) # lpSecurityAttributes = NULL
    Emit-Win64CallIat -TargetRva ([UInt32]0x30A0) -StackArguments @(
        @{ Kind = 'Immediate'; Value = 3 },
        @{ Kind = 'Immediate'; Value = 0x80 },
        @{ Kind = 'Immediate'; Value = 0 }
    ) # CreateFileA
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
function Emit-BuiltinCall {
    param([object] $Node)
    $baseDepth = [int]$script:TempDepth
    $argSlots = [System.Collections.Generic.List[int]]::new()
    switch ($Node.Builtin) {
        'AbiNonvolatileProbe' {
            Emit-NonvolatileRegisterProbe -Node $Node -BaseDepth $baseDepth
            $script:TempDepth = $baseDepth
            return
        }
        'StringLength' {
            Emit-StringExpression -Node $Node.Arguments[0]
            Emit-Bytes -Bytes ([byte[]]@(0x89, 0xD0))
            return
        }
        'CommandLine' {
            $pointerSlot=Get-TempSlotPosition -Depth $baseDepth
            $script:TempDepth=$baseDepth+1
            Emit-Win64CallIat -TargetRva ([UInt32]0x3190) # GetCommandLineA
            Emit-StoreRaxFrame -SlotPosition $pointerSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC1)) # RCX = command line
            Emit-Win64CallIat -TargetRva ([UInt32]0x31A0) # lstrlenA
            Emit-Bytes -Bytes ([byte[]]@(0x89,0xC2)) # EDX = byte length
            Emit-LoadRaxFrame -SlotPosition $pointerSlot
            $script:TempDepth=$baseDepth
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
        'ReadFile' {
            $pathSlot=$argSlots[0]
            $handleSlot=Get-TempSlotPosition -Depth ($baseDepth+1)
            $lengthSlot=Get-TempSlotPosition -Depth ($baseDepth+2)
            $sizeSlot=Get-TempSlotPosition -Depth ($baseDepth+3)
            $bufferSlot=Get-TempSlotPosition -Depth ($baseDepth+4)
            $fileSizeScratch=$script:ActiveContext.ScratchPosition
            $readCountScratch=$script:ActiveContext.ScratchPosition+0x1000
            $script:TempDepth=$baseDepth+5
            Emit-CreateFileForPath -PathSlot $pathSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xF8,0xFF)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
            Emit-StoreRaxFrame -SlotPosition $handleSlot
            Emit-LoadRcxFrame -SlotPosition $handleSlot
            Emit-LeaRdxFrame -SlotPosition $fileSizeScratch
            Emit-Win64CallIat -TargetRva ([UInt32]0x30A8) # GetFileSizeEx
            Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x83,0xBD)); Emit-I32 -Value (Get-FrameDisp -SlotPosition ($fileSizeScratch+4))
            Emit-Bytes -Bytes ([byte[]]@(0x00)); Emit-JumpConditional -ConditionCode 0x85 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x81,0xBD)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $fileSizeScratch)
            Emit-I32 -Value 0x00100000; Emit-JumpConditional -ConditionCode 0x87 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x8B,0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $fileSizeScratch)
            Emit-StoreEaxFrame -SlotPosition $lengthSlot
            Emit-Bytes -Bytes ([byte[]]@(0x83,0xC0,0x01,0x89,0xC0))
            Emit-StoreRaxFrame -SlotPosition $sizeSlot
            Emit-HeapBufferAllocation -ByteCountSlot $sizeSlot
            Emit-StoreRaxFrame -SlotPosition $bufferSlot
            Emit-LoadRcxFrame -SlotPosition $handleSlot
            Emit-LoadRdxFrame -SlotPosition $bufferSlot
            Emit-LoadEaxFrame -SlotPosition $lengthSlot
            Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC0))
            Emit-LeaR9Frame -SlotPosition $readCountScratch
            Emit-Win64CallIat -TargetRva ([UInt32]0x30B0) -StackArguments @(@{Kind='Immediate';Value=0}) # ReadFile
            Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x8B,0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $readCountScratch)
            Emit-StoreEaxFrame -SlotPosition $lengthSlot
            Emit-LoadRaxFrame -SlotPosition $bufferSlot
            Emit-LoadEdxFrame -SlotPosition $lengthSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xD2,0x48,0x01,0xD0,0xC6,0x00,0x00))
            Emit-LoadRcxFrame -SlotPosition $handleSlot
            Emit-Win64CallIat -TargetRva ([UInt32]0x30B8) # CloseHandle
            Emit-LoadRaxFrame -SlotPosition $bufferSlot
            Emit-LoadEdxFrame -SlotPosition $lengthSlot
            $script:TempDepth=$baseDepth
            return
        }
        'WriteFile' {
            $pathSlot=$argSlots[0]; $contentSlot=$argSlots[1]
            $handleSlot=Get-TempSlotPosition -Depth ($baseDepth+2)
            $writtenScratch=$script:ActiveContext.ScratchPosition+0x1000
            $script:TempDepth=$baseDepth+3
            Emit-LoadRaxFrame -SlotPosition $pathSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC1,0xBA,0x00,0x00,0x00,0x40,0x45,0x33,0xC0,0x45,0x33,0xC9))
            Emit-Win64CallIat -TargetRva ([UInt32]0x30A0) -StackArguments @(
                @{Kind='Immediate';Value=2},
                @{Kind='Immediate';Value=0x80},
                @{Kind='Immediate';Value=0}
            ) # CreateFileA, CREATE_ALWAYS
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xF8,0xFF)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
            Emit-StoreRaxFrame -SlotPosition $handleSlot
            Emit-LoadRcxFrame -SlotPosition $handleSlot
            Emit-LoadRdxFrame -SlotPosition $contentSlot
            Emit-LoadEaxFrame -SlotPosition ($contentSlot+8)
            Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC0))
            Emit-LeaR9Frame -SlotPosition $writtenScratch
            Emit-Win64CallIat -TargetRva ([UInt32]0x3078) -StackArguments @(@{Kind='Immediate';Value=0}) # WriteFile
            Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
            Emit-LoadRcxFrame -SlotPosition $handleSlot
            Emit-Win64CallIat -TargetRva ([UInt32]0x30B8) # CloseHandle
            Emit-Bytes -Bytes ([byte[]]@(0x8B,0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $writtenScratch)
            $script:TempDepth=$baseDepth
            return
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
            Emit-Win64CallIat -TargetRva ([UInt32]0x30B0) -StackArguments @(
                @{ Kind = 'Immediate'; Value = 0 }
            ) # ReadFile; Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failRead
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
            Emit-Win64CallIat -TargetRva ([UInt32]0x30B0) -StackArguments @(
                @{ Kind = 'Immediate'; Value = 0 }
            ) # ReadFile; Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failRead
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
            Emit-Win64CallIat -TargetRva ([UInt32]0x30F0) -StackArguments @(
                @{ Kind = 'Immediate'; Value = -2147483648 },
                @{ Kind = 'Immediate'; Value = -2147483648 },
                @{ Kind = 'Immediate'; Value = 320 },
                @{ Kind = 'Immediate'; Value = 240 },
                @{ Kind = 'Immediate'; Value = 0 },
                @{ Kind = 'Immediate'; Value = 0 },
                @{ Kind = 'FrameQword'; SlotPosition = $instanceSlot },
                @{ Kind = 'Immediate'; Value = 0 }
            ) # CreateWindowExA; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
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
    Emit-Win64CallIat -TargetRva ([UInt32]0x3108) -StackArguments @(
        @{ Kind = 'Immediate'; Value = 1 }
    ) # PeekMessageA; Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $noneLabel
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
    Emit-Win64CallIat -TargetRva ([UInt32]0x3108) -StackArguments @(
        @{ Kind = 'Immediate'; Value = 1 }
    ) # PeekMessageA; Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $checkWindow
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
    Emit-Bytes -Bytes ([byte[]]@(0x33, 0xC9, 0x48, 0x83, 0xEC, 0x20)); Emit-CallIat -TargetRva ([UInt32]0x30C0); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x20)) # GetModuleHandleA(NULL)
    Emit-StoreRaxFrame -SlotPosition ($scratch + 0xD0) # hInstance
    Emit-Bytes -Bytes ([byte[]]@(0x33, 0xC9)); Emit-DataAddress -DataItem (Register-DataConstant -Value 'STATIC'); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC2))
    Emit-LoadRaxFrame -SlotPosition $titleSlot; Emit-Bytes -Bytes ([byte[]]@(0x49, 0x89, 0xC0))
    Emit-Bytes -Bytes ([byte[]]@(0x41, 0xB9, 0x00, 0x00, 0xCF, 0x10)) # WS_OVERLAPPEDWINDOW | WS_VISIBLE
    Emit-Win64CallIat -TargetRva ([UInt32]0x30F0) -StackArguments @(
        @{ Kind = 'Immediate'; Value = -2147483648 },
        @{ Kind = 'Immediate'; Value = -2147483648 },
        @{ Kind = 'Immediate'; Value = 960 },
        @{ Kind = 'Immediate'; Value = 540 },
        @{ Kind = 'Immediate'; Value = 0 },
        @{ Kind = 'Immediate'; Value = 0 },
        @{ Kind = 'FrameQword'; SlotPosition = ($scratch + 0xD0) },
        @{ Kind = 'Immediate'; Value = 0 }
    ); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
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
    Emit-Win64CallIat -TargetRva ([UInt32]0x3130) -StackArguments @(
        @{ Kind = 'Immediate'; Value = 0 },
        @{ Kind = 'Immediate'; Value = 0 },
        @{ Kind = 'Immediate'; Value = 7 },
        @{ Kind = 'FrameAddress'; SlotPosition = $scratch },
        @{ Kind = 'FrameAddress'; SlotPosition = $swapSlot },
        @{ Kind = 'FrameAddress'; SlotPosition = $deviceSlot },
        @{ Kind = 'FrameAddress'; SlotPosition = $featureSlot },
        @{ Kind = 'FrameAddress'; SlotPosition = $contextSlot }
    ); Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x89 -Label $deviceCreated
    Mark-CodeLabel -Label $hardwareFailed
    # Retry using the built-in WARP software rasterizer when hardware initialization fails.
    foreach ($slot in @($swapSlot, $deviceSlot, $contextSlot)) { Emit-StoreZero64Frame -SlotPosition $slot }
    Emit-Bytes -Bytes ([byte[]]@(0x33, 0xC9, 0xBA, 0x05, 0x00, 0x00, 0x00, 0x45, 0x33, 0xC0, 0x45, 0x33, 0xC9))
    Emit-Win64CallIat -TargetRva ([UInt32]0x3130) -StackArguments @(
        @{ Kind = 'Immediate'; Value = 0 },
        @{ Kind = 'Immediate'; Value = 0 },
        @{ Kind = 'Immediate'; Value = 7 },
        @{ Kind = 'FrameAddress'; SlotPosition = $scratch },
        @{ Kind = 'FrameAddress'; SlotPosition = $swapSlot },
        @{ Kind = 'FrameAddress'; SlotPosition = $deviceSlot },
        @{ Kind = 'FrameAddress'; SlotPosition = $featureSlot },
        @{ Kind = 'FrameAddress'; SlotPosition = $contextSlot }
    ); Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x88 -Label $failLabel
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
    Emit-Win64CallIat -TargetRva ([UInt32]0x3078) -StackArguments @(
        @{ Kind = 'Immediate'; Value = 0 }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
    Emit-LoadEaxFrame -SlotPosition $bytesWrittenSlot; Emit-Bytes -Bytes ([byte[]]@(0x3B, 0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $formatLengthSlot); Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    Emit-LoadEaxFrame -SlotPosition $frameCountSlot
}
function Emit-ThreadSyncCore {
    param([int] $BaseDepth)
    $threadSlot = Get-TempSlotPosition -Depth $BaseDepth; $mutexSlot = Get-TempSlotPosition -Depth ($BaseDepth + 1)
    $threadFail = New-UniqueLabel -Prefix 'thread_sync_thread_fail'; $mutexFail = New-UniqueLabel -Prefix 'thread_sync_mutex_fail'; $mutexWaitFail = New-UniqueLabel -Prefix 'thread_sync_mutex_wait_fail'; $releaseFail = New-UniqueLabel -Prefix 'thread_sync_release_fail'; $done = New-UniqueLabel -Prefix 'thread_sync_done'
    Emit-Bytes -Bytes ([byte[]]@(0x33, 0xC9, 0x33, 0xD2)); Emit-LeaR8CodeLabel -Label '__sharnou_worker'; Emit-Bytes -Bytes ([byte[]]@(0x45, 0x33, 0xC9))
    Emit-Win64CallIat -TargetRva ([UInt32]0x30C8) -StackArguments @(
        @{ Kind = 'Immediate'; Value = 0 },
        @{ Kind = 'FrameAddress'; SlotPosition = $script:ActiveContext.ScratchPosition }
    ) # CreateThread; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $threadFail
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
function Emit-ExtendPrimitiveToRax {
    param([string] $Type)
    $info = Get-PrimitiveTypeInfo -Type $Type
    if ($null -eq $info -or $info.Boolean) { throw "Cannot extend non-numeric primitive type '$Type'." }
    switch ($info.Size) {
        1 { if ($info.Signed) { Emit-Bytes -Bytes ([byte[]]@(0x48,0x0F,0xBE,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0xB6,0xC0)) } }
        2 { if ($info.Signed) { Emit-Bytes -Bytes ([byte[]]@(0x48,0x0F,0xBF,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0xB7,0xC0)) } }
        4 { if ($info.Signed) { Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x89,0xC0)) } }
        8 { }
    }
}
function Emit-NormalizePrimitiveEax {
    param([string] $Type)
    $info = Get-PrimitiveTypeInfo -Type $Type
    if ($null -eq $info -or $info.Size -eq 8 -or $info.Boolean) { return }
    switch ($info.Size) {
        1 { if ($info.Signed) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0xBE,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0xB6,0xC0)) } }
        2 { if ($info.Signed) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0xBF,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0xB7,0xC0)) } }
        4 { }
    }
}
function Emit-CastExpression {
    param([object] $Node)
    $sourceType = [string]$Node.Operand.Type
    $targetType = [string]$Node.Type
    $sourceInfo = Get-PrimitiveTypeInfo -Type $sourceType
    $targetInfo = Get-PrimitiveTypeInfo -Type $targetType
    if ($null -eq $sourceInfo -or $null -eq $targetInfo -or -not $sourceInfo.Numeric -or -not $targetInfo.Numeric) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Internal cast lowering received a non-numeric type.'
    }

    # Preserve the source value in RAX, sign/zero extend it to its declared
    # width, and only emit a range guard when the target cannot represent every
    # value of the source type. In particular, Int64 -> Int64 is an identity
    # operation: comparing against +2^63 with a signed JGE would reject every
    # non-negative Int64 value because that bit pattern is Int64.MinValue.
    Emit-IntegerExpression -Node $Node.Operand
    Emit-ExtendPrimitiveToRax -Type $sourceType

    if (-not [bool]$Node.Value) {
        $sourceBits = [int]($sourceInfo.Size * 8)
        $targetBits = [int]($targetInfo.Size * 8)

        if ($targetInfo.Signed) {
            if ($sourceInfo.Signed) {
                if ($sourceBits -gt $targetBits) {
                    $minimum = -([System.Numerics.BigInteger]::One -shl ($targetBits - 1))
                    $maximumExclusive = ([System.Numerics.BigInteger]::One -shl ($targetBits - 1))
                    Emit-Bytes -Bytes ([byte[]]@(0x48,0xBA))
                    Emit-Bytes -Bytes ([BitConverter]::GetBytes([Int64]$minimum))
                    Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xD0)) # cmp rax,rdx
                    Emit-JumpConditional -ConditionCode 0x8C -Label '__runtime_fail' # jl
                    Emit-Bytes -Bytes ([byte[]]@(0x48,0xBA))
                    Emit-Bytes -Bytes ([BitConverter]::GetBytes([UInt64]$maximumExclusive))
                    Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xD0))
                    Emit-JumpConditional -ConditionCode 0x8D -Label '__runtime_fail' # jge
                }
            } elseif ($sourceBits -ge $targetBits) {
                # Unsigned -> signed: upper bound is exclusive and must be
                # compared unsigned, including UInt64 -> Int64.
                $maximumExclusive = [UInt64]([System.Numerics.BigInteger]::One -shl ($targetBits - 1))
                Emit-Bytes -Bytes ([byte[]]@(0x48,0xBA))
                Emit-Bytes -Bytes ([BitConverter]::GetBytes($maximumExclusive))
                Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xD0))
                Emit-JumpConditional -ConditionCode 0x83 -Label '__runtime_fail' # jae
            }
        } else {
            if ($sourceInfo.Signed) {
                Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
                Emit-JumpConditional -ConditionCode 0x88 -Label '__runtime_fail' # js
            }
            if ($sourceBits -gt $targetBits) {
                # A wider source may exceed the target's unsigned range.
                $limit = [UInt64]([System.Numerics.BigInteger]::One -shl $targetBits)
                Emit-Bytes -Bytes ([byte[]]@(0x48,0xBA))
                Emit-Bytes -Bytes ([BitConverter]::GetBytes($limit))
                Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xD0))
                Emit-JumpConditional -ConditionCode 0x83 -Label '__runtime_fail' # jae
            }
        }
    }

    # Narrow truncating casts intentionally keep the low bits; extending to the
    # target width produces the canonical signed or unsigned RAX representation.
    Emit-ExtendPrimitiveToRax -Type $targetType
}
function Emit-HeapBufferAllocation {
    param([int] $ByteCountSlot)
    Emit-Win64CallIat -TargetRva ([UInt32]0x3178) # GetProcessHeap
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC1,0xBA,0x08,0x00,0x00,0x00))
    Emit-LoadRaxFrame -SlotPosition $ByteCountSlot
    Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC0))
    Emit-Win64CallIat -TargetRva ([UInt32]0x3180) # HeapAlloc
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
}
function Emit-ArrayExpression {
    param([object] $Node)
    if ($Node.Kind -ne 'NewArray' -or -not (Test-ArrayType -Type $Node.Type)) { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Internal array allocation node is invalid.' }
    $baseDepth = [int]$script:TempDepth
    $lengthSlot = Get-TempSlotPosition -Depth $baseDepth
    $sizeSlot = Get-TempSlotPosition -Depth ($baseDepth + 1)
    $script:TempDepth = $baseDepth + 2
    Emit-IntegerExpression -Node $Node.Operand
    $lengthInfo = Get-PrimitiveTypeInfo -Type $Node.Operand.Type
    if ($lengthInfo.Signed) { Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0)); Emit-JumpConditional -ConditionCode 0x88 -Label '__runtime_fail' }
    Emit-StoreEaxFrame -SlotPosition $lengthSlot
    if ((Get-ArrayElementType -Type $Node.Type) -eq 'Int64') { Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xC0,0x48,0xC1,0xE0,0x03)) }
    else { Emit-Bytes -Bytes ([byte[]]@(0x89,0xC0)) }
    $nonZero = New-UniqueLabel -Prefix 'array_nonzero_size'
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x85 -Label $nonZero
    Emit-Bytes -Bytes ([byte[]]@(0x48,0xC7,0xC0,0x01,0x00,0x00,0x00))
    Mark-CodeLabel -Label $nonZero
    Emit-StoreRaxFrame -SlotPosition $sizeSlot
    Emit-HeapBufferAllocation -ByteCountSlot $sizeSlot
    Emit-LoadEdxFrame -SlotPosition $lengthSlot
    $script:TempDepth = $baseDepth
}
function Emit-IndexExpression {
    param([object] $Node)
    if($Node.Left.Type -eq 'String'){
        $baseDepth=[int]$script:TempDepth
        $pointerSlot=Get-TempSlotPosition -Depth $baseDepth
        $lengthSlot=Get-TempSlotPosition -Depth ($baseDepth+1)
        $indexSlot=Get-TempSlotPosition -Depth ($baseDepth+2)
        $script:TempDepth=$baseDepth+3
        Emit-StringExpression -Node $Node.Left
        Emit-StoreRaxFrame -SlotPosition $pointerSlot;Emit-StoreEdxFrame -SlotPosition $lengthSlot
        Emit-IntegerExpression -Node $Node.Right
        $indexInfo=Get-PrimitiveTypeInfo -Type $Node.Right.Type
        if($indexInfo.Signed){Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0));Emit-JumpConditional -ConditionCode 0x88 -Label '__runtime_fail'}
        Emit-StoreEaxFrame -SlotPosition $indexSlot
        Emit-Bytes -Bytes ([byte[]]@(0x3B,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition $lengthSlot)
        Emit-JumpConditional -ConditionCode 0x83 -Label '__runtime_fail'
        Emit-LoadRcxFrame -SlotPosition $pointerSlot;Emit-LoadEaxFrame -SlotPosition $indexSlot
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xC0,0x0F,0xB6,0x04,0x01))
        $script:TempDepth=$baseDepth
        return
    }
    $elementType=Get-DescriptorElementType -Type $Node.Left.Type
    if($null -eq $elementType){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Index expression requires an array or slice descriptor.'}
    Emit-IndexAddress -Node $Node
    Emit-LoadPrimitiveAtAddress -Type $elementType
}
function Emit-ArrayIndexAssignment {
    param([object] $Statement)
    $baseDepth=[int]$script:TempDepth
    $addressSlot=Get-TempSlotPosition -Depth $baseDepth
    $valueSlot=Get-TempSlotPosition -Depth ($baseDepth+1)
    $script:TempDepth=$baseDepth+2
    $indexNode=New-AstNode -Kind 'Index' -Type (Get-DescriptorElementType -Type $Statement.Type) -Left $Statement.Expression -Right $Statement.IndexExpression -Line $Statement.Line -Column $Statement.Column
    Emit-IndexAddress -Node $indexNode
    Emit-StoreRaxFrame -SlotPosition $addressSlot
    Emit-IntegerExpression -Node $Statement.ValueExpression
    Emit-StoreRaxFrame -SlotPosition $valueSlot
    Emit-LoadRaxFrame -SlotPosition $addressSlot
    Emit-StorePrimitiveAtAddress -Type (Get-DescriptorElementType -Type $Statement.Type) -ValueSlot $valueSlot
    $script:TempDepth=$baseDepth
}

function Emit-DescriptorExpression {
 param([object] $Node)
 if((Test-ArrayType -Type $Node.Type) -or (Test-SliceType -Type $Node.Type)){
  if($Node.Kind -eq 'NewArray'){Emit-ArrayExpression -Node $Node;return}
  if($Node.Kind -eq 'SliceRange'){Emit-SliceRangeExpression -Node $Node;return}
  if($Node.Kind -eq 'Variable'){
   $slot=0x80+([int]$Node.Slot*16)
   if([bool]$Node.ByReference){
    Emit-LoadRaxFrame -SlotPosition $slot
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x8B,0x08,0x8B,0x50,0x08,0x48,0x89,0xC8))
   }else{
    Emit-LoadRaxFrame -SlotPosition $slot;Emit-LoadEdxFrame -SlotPosition ($slot+8)
   }
   return
  }
 }
 Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Descriptor expression requires a named array/slice, allocation or slice-range value.'
}
function Emit-DescriptorAddress {
 param([object] $Node)
 if($Node.Kind -ne 'Variable' -or -not (Test-DescriptorType -Type $Node.Type)){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Internal descriptor arguments must be named Byte[], Int64[] or Slice<T> bindings.'}
 $slot=0x80+([int]$Node.Slot*16)
 if([bool]$Node.ByReference){Emit-LoadRaxFrame -SlotPosition $slot}else{Emit-LeaRaxFrame -SlotPosition $slot}
}
function Emit-SliceRangeExpression {
 param([object] $Node)
 $baseDepth=[int]$script:TempDepth
 $ptrSlot=Get-TempSlotPosition -Depth $baseDepth
 $lenSlot=Get-TempSlotPosition -Depth ($baseDepth+1)
 $startSlot=Get-TempSlotPosition -Depth ($baseDepth+2)
 $endSlot=Get-TempSlotPosition -Depth ($baseDepth+3)
 $script:TempDepth=$baseDepth+4
 Emit-DescriptorExpression -Node $Node.Left
 Emit-StoreRaxFrame -SlotPosition $ptrSlot;Emit-StoreEdxFrame -SlotPosition $lenSlot
 Emit-IntegerExpression -Node $Node.Arguments[0]
 $startInfo=Get-PrimitiveTypeInfo -Type $Node.Arguments[0].Type
 if($startInfo.Signed){Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0));Emit-JumpConditional -ConditionCode 0x88 -Label '__runtime_fail'}
 Emit-StoreEaxFrame -SlotPosition $startSlot
 Emit-IntegerExpression -Node $Node.Arguments[1]
 $endInfo=Get-PrimitiveTypeInfo -Type $Node.Arguments[1].Type
 if($endInfo.Signed){Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0));Emit-JumpConditional -ConditionCode 0x88 -Label '__runtime_fail'}
 Emit-StoreEaxFrame -SlotPosition $endSlot
 # Reject start > end (unsigned) and end > source length.
 Emit-LoadEaxFrame -SlotPosition $startSlot
 Emit-Bytes -Bytes ([byte[]]@(0x3B,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition $endSlot)
 Emit-JumpConditional -ConditionCode 0x87 -Label '__runtime_fail'
 Emit-LoadEaxFrame -SlotPosition $endSlot
 Emit-Bytes -Bytes ([byte[]]@(0x3B,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition $lenSlot)
 Emit-JumpConditional -ConditionCode 0x87 -Label '__runtime_fail'
 # Advance the data pointer by start * element-size and return the subrange length.
 Emit-LoadRaxFrame -SlotPosition $ptrSlot
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0x8D));Emit-I32 -Value (Get-FrameDisp -SlotPosition $startSlot)
 if((Get-SliceElementType -Type $Node.Type) -eq 'Int64'){Emit-Bytes -Bytes ([byte[]]@(0x48,0xC1,0xE1,0x03))}
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x01,0xC8))
 # Preserve the adjusted pointer before loading the length into EAX.
 Emit-StoreRaxFrame -SlotPosition $ptrSlot
 Emit-LoadEaxFrame -SlotPosition $endSlot
 Emit-Bytes -Bytes ([byte[]]@(0x2B,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition $startSlot)
 Emit-Bytes -Bytes ([byte[]]@(0x89,0xC2))
 Emit-LoadRaxFrame -SlotPosition $ptrSlot
 $script:TempDepth=$baseDepth
}
function Emit-IndexAddress {
 param([object] $Node)
 if($Node.Left.Type -eq 'String'){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Strings are immutable and do not expose addressable element storage.'}
 if(-not (Test-DescriptorType -Type $Node.Left.Type)){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Addressable indexing requires a Byte[], Int64[] or Slice<T> descriptor.'}
 $baseDepth=[int]$script:TempDepth
 $ptrSlot=Get-TempSlotPosition -Depth $baseDepth
 $lenSlot=Get-TempSlotPosition -Depth ($baseDepth+1)
 $idxSlot=Get-TempSlotPosition -Depth ($baseDepth+2)
 $script:TempDepth=$baseDepth+3
 Emit-DescriptorExpression -Node $Node.Left
 Emit-StoreRaxFrame -SlotPosition $ptrSlot;Emit-StoreEdxFrame -SlotPosition $lenSlot
 Emit-IntegerExpression -Node $Node.Right
 $indexInfo=Get-PrimitiveTypeInfo -Type $Node.Right.Type
 if($indexInfo.Signed){Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0));Emit-JumpConditional -ConditionCode 0x88 -Label '__runtime_fail'}
 Emit-StoreEaxFrame -SlotPosition $idxSlot
 Emit-Bytes -Bytes ([byte[]]@(0x3B,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition $lenSlot)
 Emit-JumpConditional -ConditionCode 0x83 -Label '__runtime_fail'
 Emit-LoadRaxFrame -SlotPosition $ptrSlot
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0x8D));Emit-I32 -Value (Get-FrameDisp -SlotPosition $idxSlot)
 if((Get-DescriptorElementType -Type $Node.Left.Type) -eq 'Int64'){Emit-Bytes -Bytes ([byte[]]@(0x48,0xC1,0xE1,0x03))}
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x01,0xC8))
 $script:TempDepth=$baseDepth
}
function Emit-LValueAddress {
 param([object] $Node)
 switch($Node.Kind){
  'Variable' {
   if([bool]$Node.ByReference){Emit-LoadRaxFrame -SlotPosition (0x80+([int]$Node.Slot*16))}
   else{Emit-LeaRaxFrame -SlotPosition (0x80+([int]$Node.Slot*16))}
   return
  }
  'StructField' {
   Emit-LValueAddress -Node $Node.Left
   if([int]$Node.Value -ne 0){Emit-Bytes -Bytes ([byte[]]@(0x48,0x05));Emit-I32 -Value ([int]$Node.Value)}
   return
  }
  'Dereference' {
   Emit-IntegerExpression -Node $Node.Operand
   Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
   Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
   return
  }
  'Index' { Emit-IndexAddress -Node $Node;return }
  default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Expression kind '{0}' is not an addressable lvalue." -f $Node.Kind) }
 }
}
function Emit-LoadPrimitiveAtAddress {
 param([string] $Type)
 $info=Get-PrimitiveTypeInfo -Type $Type
 if($null -eq $info){Throw-SourceError -Line 1 -Column 1 -Message ("Cannot load non-primitive '{0}' through a scalar pointer." -f $Type)}
 Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC2))
 if($info.Size -eq 8){Emit-Bytes -Bytes ([byte[]]@(0x49,0x8B,0x02))}
 elseif($info.Size -eq 4){if($info.Signed){Emit-Bytes -Bytes ([byte[]]@(0x41,0x8B,0x02,0x48,0x63,0xC0))}else{Emit-Bytes -Bytes ([byte[]]@(0x41,0x8B,0x02))}}
 elseif($info.Size -eq 2){if($info.Signed){Emit-Bytes -Bytes ([byte[]]@(0x41,0x0F,0xBF,0x02))}else{Emit-Bytes -Bytes ([byte[]]@(0x41,0x0F,0xB7,0x02))}}
 else{if($info.Signed){Emit-Bytes -Bytes ([byte[]]@(0x41,0x0F,0xBE,0x02))}else{Emit-Bytes -Bytes ([byte[]]@(0x41,0x0F,0xB6,0x02))}}
}
function Emit-StorePrimitiveAtAddress {
 param([string] $Type,[int] $ValueSlot)
 $info=Get-PrimitiveTypeInfo -Type $Type
 if($null -eq $info){Throw-SourceError -Line 1 -Column 1 -Message ("Cannot store non-primitive '{0}' through a scalar pointer." -f $Type)}
 Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC2))
 Emit-LoadRaxFrame -SlotPosition $ValueSlot
 if($info.Size -eq 8){Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0x02))}
 elseif($info.Size -eq 4){Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0x02))}
 elseif($info.Size -eq 2){Emit-Bytes -Bytes ([byte[]]@(0x66,0x41,0x89,0x02))}
 else{Emit-Bytes -Bytes ([byte[]]@(0x41,0x88,0x02))}
}
function Emit-StructAddress {
 param([object] $Node)
 if(-not (Test-StructType -Type $Node.Type)){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Expected an addressable struct lvalue.'}
 Emit-LValueAddress -Node $Node
}
function Emit-StructFieldRead {
 param([object] $Node)
 $info=Get-PrimitiveTypeInfo -Type $Node.Type
 if($null -eq $info){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Struct field read requires a primitive leaf field.'}
 Emit-LValueAddress -Node $Node;Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC2))
 if($info.Size -eq 8){Emit-Bytes -Bytes ([byte[]]@(0x49,0x8B,0x02))}
 elseif($info.Size -eq 4){Emit-Bytes -Bytes ([byte[]]@(0x41,0x8B,0x02))}
 elseif($info.Size -eq 2){if($info.Signed){Emit-Bytes -Bytes ([byte[]]@(0x41,0x0F,0xBF,0x02))}else{Emit-Bytes -Bytes ([byte[]]@(0x41,0x0F,0xB7,0x02))}}
 else{if($info.Signed){Emit-Bytes -Bytes ([byte[]]@(0x41,0x0F,0xBE,0x02))}else{Emit-Bytes -Bytes ([byte[]]@(0x41,0x0F,0xB6,0x02))}}
}
function Emit-StoreRaxAtStructAddress {
 param([object] $Target,[string] $Type,[int] $ValueTempPosition)
 $info=Get-PrimitiveTypeInfo -Type $Type
 if($null -eq $info){Throw-SourceError -Line $Target.Line -Column $Target.Column -Message 'Struct field assignment target must be primitive.'}
 Emit-LValueAddress -Node $Target;Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC2));Emit-LoadRaxFrame -SlotPosition $ValueTempPosition
 if($info.Size -eq 8){Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0x02))}
 elseif($info.Size -eq 4){Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0x02))}
 elseif($info.Size -eq 2){Emit-Bytes -Bytes ([byte[]]@(0x66,0x41,0x89,0x02))}
 else{Emit-Bytes -Bytes ([byte[]]@(0x41,0x88,0x02))}
}
function Emit-StructZeroAtAddress {
 param([object] $Target,[int] $Size)
 Emit-StructAddress -Node $Target;Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC2));$off=0;$left=$Size
 while($left -gt 0){
  if($left -ge 8){Emit-Bytes -Bytes ([byte[]]@(0x49,0xC7,0x82));Emit-I32 -Value $off;Emit-I32 -Value 0;$off+=8;$left-=8}
  elseif($left -ge 4){Emit-Bytes -Bytes ([byte[]]@(0x41,0xC7,0x82));Emit-I32 -Value $off;Emit-I32 -Value 0;$off+=4;$left-=4}
  elseif($left -ge 2){Emit-Bytes -Bytes ([byte[]]@(0x66,0x41,0xC7,0x82));Emit-I32 -Value $off;Emit-Bytes -Bytes ([byte[]]@(0,0));$off+=2;$left-=2}
  else{Emit-Bytes -Bytes ([byte[]]@(0x41,0xC6,0x82));Emit-I32 -Value $off;Emit-Bytes -Bytes ([byte[]]@(0));$off++;$left--}
 }
}
function Emit-StructCopyPointers {
 param([int] $Size,[int] $DestinationTemp,[int] $SourceTemp)
 Emit-LoadRaxFrame -SlotPosition $DestinationTemp;Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC2))
 Emit-LoadRaxFrame -SlotPosition $SourceTemp;Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC3))
 $off=0;$left=$Size
 while($left -gt 0){
  if($left -ge 8){Emit-Bytes -Bytes ([byte[]]@(0x49,0x8B,0x83));Emit-I32 -Value $off;Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0x82));Emit-I32 -Value $off;$off+=8;$left-=8}
  elseif($left -ge 4){Emit-Bytes -Bytes ([byte[]]@(0x41,0x8B,0x83));Emit-I32 -Value $off;Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0x82));Emit-I32 -Value $off;$off+=4;$left-=4}
  elseif($left -ge 2){Emit-Bytes -Bytes ([byte[]]@(0x41,0x0F,0xB7,0x83));Emit-I32 -Value $off;Emit-Bytes -Bytes ([byte[]]@(0x66,0x41,0x89,0x82));Emit-I32 -Value $off;$off+=2;$left-=2}
  else{Emit-Bytes -Bytes ([byte[]]@(0x41,0x0F,0xB6,0x83));Emit-I32 -Value $off;Emit-Bytes -Bytes ([byte[]]@(0x41,0x88,0x82));Emit-I32 -Value $off;$off++;$left--}
 }
}
function Emit-StructCopy {
 param([object] $Destination,[object] $Source,[string] $Type)
 $layout=$script:StructTypes[$Type];$base=[int]$script:TempDepth
 Emit-StructAddress -Node $Destination;Emit-StoreRaxFrame -SlotPosition (Get-TempSlotPosition -Depth $base);$script:TempDepth++
 Emit-StructAddress -Node $Source;Emit-StoreRaxFrame -SlotPosition (Get-TempSlotPosition -Depth $script:TempDepth);$script:TempDepth++
 Emit-StructCopyPointers -Size ([int]$layout.Size) -DestinationTemp (Get-TempSlotPosition -Depth $base) -SourceTemp (Get-TempSlotPosition -Depth ($base+1))
 $script:TempDepth=$base
}
function Emit-StructInitialize {
 param([object] $Target,[object] $Literal)
 $layout=$script:StructTypes[$Target.Type];Emit-StructZeroAtAddress -Target $Target -Size ([int]$layout.Size)
 foreach($item in $Literal.Arguments){
  $parentOffset=0;if($Target.Kind -eq 'StructField'){$parentOffset=[int]$Target.Value}
  $fieldTarget=New-AstNode -Kind 'StructField' -Type $item.Type -Name $Target.Name -Slot $Target.Slot -Value ([int]$item.Offset) -ByReference ([bool]$Target.ByReference) -BorrowOrigin $Target.BorrowOrigin -BorrowOwner $Target.BorrowOwner -Left $Target -Symbol $Target.Symbol -Line $item.Line -Column $item.Column
  if(Test-StructType -Type $item.Type){
   if($item.Expression.Kind -eq 'StructLiteral'){Emit-StructInitialize -Target $fieldTarget -Literal $item.Expression}
   else{Emit-StructCopy -Destination $fieldTarget -Source $item.Expression -Type $item.Type}
  }else{
   $temp=Get-TempSlotPosition -Depth $script:TempDepth
   Emit-IntegerExpression -Node $item.Expression;Emit-StoreRaxFrame -SlotPosition $temp
   Emit-StoreRaxAtStructAddress -Target $fieldTarget -Type $item.Type -ValueTempPosition $temp
  }
 }
}
function Emit-StructReturn {
 param([object] $Source,[string] $Type)
 $layout=$script:StructTypes[$Type];$base=[int]$script:TempDepth
 Emit-StructAddress -Node $Source;Emit-StoreRaxFrame -SlotPosition (Get-TempSlotPosition -Depth $base);$script:TempDepth++
 Emit-LoadRaxFrame -SlotPosition 0x80;Emit-StoreRaxFrame -SlotPosition (Get-TempSlotPosition -Depth $script:TempDepth);$script:TempDepth++
 Emit-StructCopyPointers -Size ([int]$layout.Size) -DestinationTemp (Get-TempSlotPosition -Depth ($base+1)) -SourceTemp (Get-TempSlotPosition -Depth $base)
 Emit-LoadRaxFrame -SlotPosition (Get-TempSlotPosition -Depth ($base+1));$script:TempDepth=$base
}
function Emit-StructCallToDestination {
 param([object] $Node,[object] $Destination)
 if(-not (Test-StructType -Type $Node.Type)){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Expected a struct-returning internal function.'}
 $base=[int]$script:TempDepth
 Emit-StructAddress -Node $Destination;Emit-StoreRaxFrame -SlotPosition (Get-TempSlotPosition -Depth $base);$script:TempDepth++
 foreach($arg in $Node.Arguments){
  if(Test-StructType -Type $arg.Type){Emit-StructAddress -Node $arg}
  elseif(Test-DescriptorType -Type $arg.Type){Emit-DescriptorAddress -Node $arg}
  else{Emit-IntegerExpression -Node $arg}
  Emit-StoreRaxFrame -SlotPosition (Get-TempSlotPosition -Depth $script:TempDepth);$script:TempDepth++
 }
 $total=$Node.Arguments.Count+1
 if($total -gt 16){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Struct-returning calls support at most 15 explicit arguments.'}
 $stack=[Math]::Max(0,$total-4);$frame=Align-Up -Value (0x20+($stack*8)) -Alignment 0x10
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x81,0xEC));Emit-I32 -Value $frame
 for($i=0;$i -lt $total;$i++){
  Emit-LoadRaxFrame -SlotPosition (Get-TempSlotPosition -Depth ($base+$i))
  if($i -lt 4){switch($i){0{Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC1))}1{Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2))}2{Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC0))}3{Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC1))}}
  }else{Emit-StackArgumentRax -Offset (0x20+(($i-4)*8))}
 }
 Emit-CallFunction -Name $Node.Name;Emit-Bytes -Bytes ([byte[]]@(0x48,0x81,0xC4));Emit-I32 -Value $frame;$script:TempDepth=$base
}

function Emit-SliceReturn {
 param([object] $Source)
 $base=[int]$script:TempDepth
 $ptrSlot=Get-TempSlotPosition -Depth $base
 $lenSlot=Get-TempSlotPosition -Depth ($base+1)
 $script:TempDepth=$base+2
 Emit-DescriptorExpression -Node $Source
 Emit-StoreRaxFrame -SlotPosition $ptrSlot;Emit-StoreEdxFrame -SlotPosition $lenSlot
 Emit-LoadRaxFrame -SlotPosition 0x80
 Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC2))
 Emit-LoadRaxFrame -SlotPosition $ptrSlot
 Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0x02))
 Emit-LoadEaxFrame -SlotPosition $lenSlot
 Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0x42,0x08))
 Emit-LoadRaxFrame -SlotPosition 0x80
 $script:TempDepth=$base
}
function Emit-SliceCallToDestination {
 param([object] $Node,[object] $Destination)
 if(-not (Test-SliceType -Type $Node.Type)){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Expected a Slice<T>-returning internal function.'}
 if([string]::IsNullOrWhiteSpace([string]$Node.Name)){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Slice-return Call AST is missing callee name (kind={0}, builtin={1}, arguments={2})." -f $Node.Kind,$Node.Builtin,$Node.Arguments.Count)}
 $base=[int]$script:TempDepth
 Emit-DescriptorAddress -Node $Destination
 Emit-StoreRaxFrame -SlotPosition (Get-TempSlotPosition -Depth $base);$script:TempDepth++
 foreach($arg in $Node.Arguments){
  if(Test-StructType -Type $arg.Type){Emit-StructAddress -Node $arg}
  elseif(Test-DescriptorType -Type $arg.Type){Emit-DescriptorAddress -Node $arg}
  else{Emit-IntegerExpression -Node $arg}
  Emit-StoreRaxFrame -SlotPosition (Get-TempSlotPosition -Depth $script:TempDepth);$script:TempDepth++
 }
 $total=$Node.Arguments.Count+1
 if($total -gt 16){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Slice-returning calls support at most 15 explicit arguments.'}
 $stack=[Math]::Max(0,$total-4);$frame=Align-Up -Value (0x20+($stack*8)) -Alignment 0x10
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x81,0xEC));Emit-I32 -Value $frame
 for($i=0;$i -lt $total;$i++){
  Emit-LoadRaxFrame -SlotPosition (Get-TempSlotPosition -Depth ($base+$i))
  if($i -lt 4){switch($i){0{Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC1))}1{Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2))}2{Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC0))}3{Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC1))}}
  }else{Emit-StackArgumentRax -Offset (0x20+(($i-4)*8))}
 }
 Emit-CallFunction -Name $Node.Name
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x81,0xC4));Emit-I32 -Value $frame
 $script:TempDepth=$base
}
function Emit-IntegerExpression {
    param([object] $Node)
    $nodeInfo = Get-PrimitiveTypeInfo -Type ([string]$Node.Type)
    if($Node.Kind -eq 'AddressOf'){Emit-LValueAddress -Node $Node.Operand;return}
    if($Node.Kind -eq 'Dereference'){
        if(Test-StructType -Type $Node.Type){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'A dereferenced struct is an aggregate lvalue; use it as a struct value or select a field.'}
        Emit-LValueAddress -Node $Node
        Emit-LoadPrimitiveAtAddress -Type $Node.Type
        return
    }
    if($Node.Kind -eq 'Null'){Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0));return}
    if((Test-PointerType -Type $Node.Type) -and $Node.Kind -eq 'Variable'){Emit-LoadRaxFrame -SlotPosition (0x80+([int]$Node.Slot*16));return}
    if ($Node.Kind -eq 'Cast') { Emit-CastExpression -Node $Node; return }
    if ($Node.Kind -eq 'Comparison' -and (Get-PrimitiveTypeInfo -Type $Node.Left.Type).Size -eq 8) {
        $leftSlot = Get-TempSlotPosition -Depth $script:TempDepth
        Emit-IntegerExpression -Node $Node.Left
        Emit-StoreRaxFrame -SlotPosition $leftSlot
        $script:TempDepth++
        Emit-IntegerExpression -Node $Node.Right
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2))
        $script:TempDepth--
        Emit-LoadRaxFrame -SlotPosition $leftSlot
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xD0))
        $unsigned = -not (Get-PrimitiveTypeInfo -Type $Node.Left.Type).Signed
        switch ($Node.Operator) {
            '<'  { if ($unsigned) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x92,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x9C,0xC0)) } }
            '>'  { if ($unsigned) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x97,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x9F,0xC0)) } }
            '<=' { if ($unsigned) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x96,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x9E,0xC0)) } }
            '>=' { if ($unsigned) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x93,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x9D,0xC0)) } }
            '==' { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x94,0xC0)) }
            '!=' { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x95,0xC0)) }
            default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Unsupported comparison operator '{0}'." -f $Node.Operator) }
        }
        Emit-Bytes -Bytes ([byte[]]@(0x0F,0xB6,0xC0))
        return
    }
    if ($Node.Kind -eq 'Integer' -and $null -ne $nodeInfo -and $nodeInfo.Size -eq 8) {
        Emit-Bytes -Bytes ([byte[]]@(0x48,0xB8))
        if ($nodeInfo.Signed) {
            Emit-Bytes -Bytes ([BitConverter]::GetBytes([Int64]$Node.Value))
        } else {
            Emit-Bytes -Bytes ([BitConverter]::GetBytes([UInt64]$Node.Value))
        }
        return
    }
    if ($nodeInfo -and $nodeInfo.Size -eq 8 -and $Node.Kind -eq 'Variable') {
        Emit-LoadRaxFrame -SlotPosition (0x80 + ([int]$Node.Slot * 16))
        return
    }
    if ($nodeInfo -and $nodeInfo.Size -eq 8 -and $Node.Kind -eq 'Unary') {
        Emit-IntegerExpression -Node $Node.Operand
        if ($Node.Operator -eq '-') { Emit-Bytes -Bytes ([byte[]]@(0x48,0xF7,0xD8)) }
        return
    }
    if ($nodeInfo -and $nodeInfo.Size -eq 8 -and $Node.Kind -eq 'Binary') {
        $leftSlot = Get-TempSlotPosition -Depth $script:TempDepth
        Emit-IntegerExpression -Node $Node.Left
        Emit-StoreRaxFrame -SlotPosition $leftSlot
        $script:TempDepth++
        Emit-IntegerExpression -Node $Node.Right
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2)) # RDX = right
        $script:TempDepth--
        Emit-LoadRaxFrame -SlotPosition $leftSlot
        switch ($Node.Operator) {
            '+' { Emit-Bytes -Bytes ([byte[]]@(0x48,0x01,0xD0)) }
            '-' { Emit-Bytes -Bytes ([byte[]]@(0x48,0x29,0xD0)) }
            '*' { Emit-Bytes -Bytes ([byte[]]@(0x48,0x0F,0xAF,0xC2)) }
            '/' {
                Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xD1,0x48,0x85,0xC9))
                Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
                if ($nodeInfo.Signed) { Emit-Bytes -Bytes ([byte[]]@(0x48,0x99,0x48,0xF7,0xF9)) }
                else { Emit-Bytes -Bytes ([byte[]]@(0x31,0xD2,0x48,0xF7,0xF1)) }
            }
            default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Unsupported arithmetic operator '{0}'." -f $Node.Operator) }
        }
        return
    }
    if ($Node.Kind -eq 'Comparison' -and (Get-PrimitiveTypeInfo -Type $Node.Left.Type).Size -eq 8) {
        $leftSlot = Get-TempSlotPosition -Depth $script:TempDepth
        Emit-IntegerExpression -Node $Node.Left
        Emit-StoreRaxFrame -SlotPosition $leftSlot
        $script:TempDepth++
        Emit-IntegerExpression -Node $Node.Right
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2)) # RDX = right
        $script:TempDepth--
        Emit-LoadRaxFrame -SlotPosition $leftSlot
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xD0)) # CMP RAX,RDX
        $unsigned = -not (Get-PrimitiveTypeInfo -Type $Node.Left.Type).Signed
        switch ($Node.Operator) {
            '<'  { if ($unsigned) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x92,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x9C,0xC0)) } }
            '>'  { if ($unsigned) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x97,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x9F,0xC0)) } }
            '<=' { if ($unsigned) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x96,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x9E,0xC0)) } }
            '>=' { if ($unsigned) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x93,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x9D,0xC0)) } }
            '==' { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x94,0xC0)) }
            '!=' { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x95,0xC0)) }
            default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Unsupported comparison operator '{0}'." -f $Node.Operator) }
        }
        Emit-Bytes -Bytes ([byte[]]@(0x0F,0xB6,0xC0))
        return
    }
    switch ($Node.Kind) {
        'Index' { Emit-IndexExpression -Node $Node; return }
        'Length' {
            if ($Node.Operand.Type -eq 'String') { Emit-StringExpression -Node $Node.Operand }
            elseif (Test-DescriptorType -Type $Node.Operand.Type) { Emit-DescriptorExpression -Node $Node.Operand }
            else { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'len received an unsupported expression type.' }
            Emit-Bytes -Bytes ([byte[]]@(0x89,0xD0))
            return
        }
        'Integer' { Emit-Bytes -Bytes ([byte[]]@(0xB8)); Emit-I32 -Value ([long]$Node.Value); return }
        'Boolean' { Emit-Bytes -Bytes ([byte[]]@(0xB8)); Emit-I32 -Value ([int]([bool]$Node.Value)); return }
        'Variable' {
            if(Test-PointerType -Type $Node.Type){Emit-LoadRaxFrame -SlotPosition (0x80+([int]$Node.Slot*16));return}
            if (-not (Test-NumericType -Type $Node.Type) -and $Node.Type -ne 'Boolean') { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Internal type error: numeric primitive or Boolean expression expected.' }
            Emit-LoadEaxFrame -SlotPosition (0x80 + ([int]$Node.Slot * 16))
            return
        }
        'StructField' {if(Test-StructType -Type $Node.Type){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Nested struct field is an aggregate address; select a primitive leaf.'};Emit-StructFieldRead -Node $Node;return}
        'Unary' {
            Emit-IntegerExpression -Node $Node.Operand
            if ($Node.Operator -eq '-') {
                Emit-Bytes -Bytes ([byte[]]@(0xF7,0xD8))
                if ($Node.Type -eq 'Integer') { Emit-JumpConditional -ConditionCode 0x80 -Label '__runtime_fail' }
                Emit-NormalizePrimitiveEax -Type $Node.Type
            }
            return
        }
        'Not' {
            Emit-IntegerExpression -Node $Node.Operand
            Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0,0x0F,0x94,0xC0,0x0F,0xB6,0xC0))
            return
        }
        'Logical' {
            $trueLabel = New-UniqueLabel -Prefix 'logical_true'
            $falseLabel = New-UniqueLabel -Prefix 'logical_false'
            $doneLabel = New-UniqueLabel -Prefix 'logical_done'
            Emit-IntegerExpression -Node $Node.Left
            Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
            if ($Node.Operator -eq '&&') {
                Emit-JumpConditional -ConditionCode 0x84 -Label $falseLabel
                Emit-IntegerExpression -Node $Node.Right
                Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
                Emit-JumpConditional -ConditionCode 0x85 -Label $trueLabel
                Mark-CodeLabel -Label $falseLabel
                Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0))
                Emit-Jump -Label $doneLabel
                Mark-CodeLabel -Label $trueLabel
                Emit-Bytes -Bytes ([byte[]]@(0xB8,0x01,0x00,0x00,0x00))
            } elseif ($Node.Operator -eq '||') {
                Emit-JumpConditional -ConditionCode 0x85 -Label $trueLabel
                Emit-IntegerExpression -Node $Node.Right
                Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
                Emit-JumpConditional -ConditionCode 0x85 -Label $trueLabel
                Mark-CodeLabel -Label $falseLabel
                Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0))
                Emit-Jump -Label $doneLabel
                Mark-CodeLabel -Label $trueLabel
                Emit-Bytes -Bytes ([byte[]]@(0xB8,0x01,0x00,0x00,0x00))
            } else { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Unsupported logical operator '{0}'." -f $Node.Operator) }
            Mark-CodeLabel -Label $doneLabel
            return
        }
        'Comparison' {
            Emit-IntegerExpression -Node $Node.Left
            $tempSlot = Get-TempSlotPosition -Depth $script:TempDepth
            Emit-StoreEaxFrame -SlotPosition $tempSlot
            $script:TempDepth++
            Emit-IntegerExpression -Node $Node.Right
            $script:TempDepth--
            Emit-Bytes -Bytes ([byte[]]@(0x89,0xC1))
            Emit-LoadEaxFrame -SlotPosition $tempSlot
            Emit-Bytes -Bytes ([byte[]]@(0x39,0xC8))
            $comparisonInfo = Get-PrimitiveTypeInfo -Type $Node.Left.Type
            $unsignedComparison = ($null -ne $comparisonInfo -and -not $comparisonInfo.Signed)
            switch ($Node.Operator) {
                '<'  { if ($unsignedComparison) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x92,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x9C,0xC0)) } }
                '>'  { if ($unsignedComparison) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x97,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x9F,0xC0)) } }
                '<=' { if ($unsignedComparison) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x96,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x9E,0xC0)) } }
                '>=' { if ($unsignedComparison) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x93,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x9D,0xC0)) } }
                '==' { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x94,0xC0)) }
                '!=' { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x95,0xC0)) }
                default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Unsupported comparison operator '{0}'." -f $Node.Operator) }
            }
            Emit-Bytes -Bytes ([byte[]]@(0x0F,0xB6,0xC0))
            return
        }
        'Binary' {
            $binaryInfo = Get-PrimitiveTypeInfo -Type $Node.Type
            $tempSlot = Get-TempSlotPosition -Depth $script:TempDepth
            Emit-IntegerExpression -Node $Node.Left
            if ($null -ne $binaryInfo -and $binaryInfo.Size -eq 8) { Emit-StoreRaxFrame -SlotPosition $tempSlot } else { Emit-StoreEaxFrame -SlotPosition $tempSlot }
            $script:TempDepth++
            Emit-IntegerExpression -Node $Node.Right
            $script:TempDepth--
            if ($null -ne $binaryInfo -and $binaryInfo.Size -eq 8) {
                Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2))
                Emit-LoadRaxFrame -SlotPosition $tempSlot
                switch ($Node.Operator) {
                    '+' { Emit-Bytes -Bytes ([byte[]]@(0x48,0x01,0xD0)) }
                    '-' { Emit-Bytes -Bytes ([byte[]]@(0x48,0x29,0xD0)) }
                    '*' { Emit-Bytes -Bytes ([byte[]]@(0x48,0x0F,0xAF,0xC2)) }
                    '/' {
                        Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xD1,0x48,0x85,0xC9))
                        Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
                        if ($binaryInfo.Signed) { Emit-Bytes -Bytes ([byte[]]@(0x48,0x99,0x48,0xF7,0xF9)) }
                        else { Emit-Bytes -Bytes ([byte[]]@(0x31,0xD2,0x48,0xF7,0xF1)) }
                    }
                    default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Unsupported arithmetic operator '{0}'." -f $Node.Operator) }
                }
            } else {
                Emit-Bytes -Bytes ([byte[]]@(0x89,0xC1))
                Emit-LoadEaxFrame -SlotPosition $tempSlot
                switch ($Node.Operator) {
                    '+' { Emit-Bytes -Bytes ([byte[]]@(0x01,0xC8)); if ($Node.Type -eq 'Integer') { Emit-JumpConditional -ConditionCode 0x80 -Label '__runtime_fail' } }
                    '-' { Emit-Bytes -Bytes ([byte[]]@(0x29,0xC8)); if ($Node.Type -eq 'Integer') { Emit-JumpConditional -ConditionCode 0x80 -Label '__runtime_fail' } }
                    '*' { Emit-Bytes -Bytes ([byte[]]@(0x0F,0xAF,0xC1)); if ($Node.Type -eq 'Integer') { Emit-JumpConditional -ConditionCode 0x80 -Label '__runtime_fail' } }
                    '/' {
                        Emit-Bytes -Bytes ([byte[]]@(0x85,0xC9)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
                        Emit-Bytes -Bytes ([byte[]]@(0x3D,0x00,0x00,0x00,0x80))
                        $continueLabel = New-UniqueLabel -Prefix 'divide_continue'
                        Emit-JumpConditional -ConditionCode 0x85 -Label $continueLabel
                        Emit-Bytes -Bytes ([byte[]]@(0x83,0xF9,0xFF)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
                        Mark-CodeLabel -Label $continueLabel
                        Emit-Bytes -Bytes ([byte[]]@(0x99,0xF7,0xF9))
                    }
                    default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Unsupported arithmetic operator '{0}'." -f $Node.Operator) }
                }
                Emit-NormalizePrimitiveEax -Type $Node.Type
            }
            return
        }
        'Call' {
            if (-not [string]::IsNullOrEmpty([string]$Node.Builtin)) { Emit-BuiltinCall -Node $Node; return }
            if(Test-SliceType -Type $Node.Type){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Slice-returning calls must initialize a named Slice<T> destination.'}
            $baseDepth = [int]$script:TempDepth
            $argumentCount = [int]$Node.Arguments.Count
            if ($argumentCount -gt 16) { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message "Function calls support at most 16 primitive arguments under the current Windows x64 ABI subset." }
            for ($i = 0; $i -lt $argumentCount; $i++) {
                if(Test-StructType -Type $Node.Arguments[$i].Type){Emit-StructAddress -Node $Node.Arguments[$i];Emit-StoreRaxFrame -SlotPosition (Get-TempSlotPosition -Depth $script:TempDepth)}
                elseif(Test-DescriptorType -Type $Node.Arguments[$i].Type){Emit-DescriptorAddress -Node $Node.Arguments[$i];Emit-StoreRaxFrame -SlotPosition (Get-TempSlotPosition -Depth $script:TempDepth)}
                else{Emit-IntegerExpression -Node $Node.Arguments[$i];$argInfo=Get-PrimitiveTypeInfo -Type $Node.Arguments[$i].Type;if(($null -ne $argInfo -and $argInfo.Size -eq 8) -or (Test-PointerType -Type $Node.Arguments[$i].Type)){Emit-StoreRaxFrame -SlotPosition (Get-TempSlotPosition -Depth $script:TempDepth)}else{Emit-StoreEaxFrame -SlotPosition (Get-TempSlotPosition -Depth $script:TempDepth)}}
                $script:TempDepth++
            }
            $stackArgumentCount = [Math]::Max(0, $argumentCount - 4)
            $callFrameSize = Align-Up -Value (0x20 + ($stackArgumentCount * 8)) -Alignment 0x10
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x81,0xEC)); Emit-I32 -Value $callFrameSize
            for ($i = 0; $i -lt [Math]::Min(4, $argumentCount); $i++) {
                $argInfo = Get-PrimitiveTypeInfo -Type $Node.Arguments[$i].Type
                if ((Test-StructType -Type $Node.Arguments[$i].Type) -or (Test-PointerType -Type $Node.Arguments[$i].Type) -or (Test-DescriptorType -Type $Node.Arguments[$i].Type) -or ($null -ne $argInfo -and $argInfo.Size -eq 8)) {
                    Emit-LoadRaxFrame -SlotPosition (Get-TempSlotPosition -Depth ($baseDepth + $i))
                    switch ($i) {
                        0 { Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC1)) }
                        1 { Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2)) }
                        2 { Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC0)) }
                        3 { Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC1)) }
                    }
                } else {
                    Emit-LoadEaxFrame -SlotPosition (Get-TempSlotPosition -Depth ($baseDepth + $i))
                    switch ($i) {
                        0 { Emit-Bytes -Bytes ([byte[]]@(0x89,0xC1)) }
                        1 { Emit-Bytes -Bytes ([byte[]]@(0x89,0xC2)) }
                        2 { Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC0)) }
                        3 { Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC1)) }
                    }
                }
            }
            for ($i = 4; $i -lt $argumentCount; $i++) {
                $argInfo = Get-PrimitiveTypeInfo -Type $Node.Arguments[$i].Type
                if ((Test-StructType -Type $Node.Arguments[$i].Type) -or (Test-PointerType -Type $Node.Arguments[$i].Type) -or (Test-DescriptorType -Type $Node.Arguments[$i].Type) -or ($null -ne $argInfo -and $argInfo.Size -eq 8)) { Emit-LoadRaxFrame -SlotPosition (Get-TempSlotPosition -Depth ($baseDepth + $i)) }
                else { Emit-LoadEaxFrame -SlotPosition (Get-TempSlotPosition -Depth ($baseDepth + $i)) }
                Emit-StackArgumentRax -Offset (0x20 + (($i - 4) * 8))
            }
            Emit-CallFunction -Name $Node.Name
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x81,0xC4)); Emit-I32 -Value $callFrameSize
            $script:TempDepth -= $argumentCount
            return
        }
        default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Internal code-generation error: unsupported numeric expression node '{0}'." -f $Node.Kind) }
    }
}
function Emit-StringExpression {
    param([object] $Node)
    switch ($Node.Kind) {
        'Call' {
            if ($Node.Type -ne 'String' -or [string]::IsNullOrEmpty([string]$Node.Builtin)) {
                Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Only native helpers returning String may be used as a string expression.'
            }
            Emit-BuiltinCall -Node $Node
            return
        }
        'String' {
            $item = Register-DataConstant -Value ([string]$Node.Value)
            Emit-DataAddress -DataItem $item
            Emit-Bytes -Bytes ([byte[]]@(0xBA))
            Emit-I32 -Value ([System.Text.Encoding]::ASCII.GetByteCount([string]$Node.Value))
            return
        }
        'Variable' {
            if ($Node.Type -ne 'String') { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Internal type error: string expression expected.' }
            $slotPosition = 0x80 + ([int]$Node.Slot * 16)
            Emit-LoadRaxFrame -SlotPosition $slotPosition
            Emit-LoadEdxFrame -SlotPosition ($slotPosition + 8)
            return
        }
        'Concat' {
            $baseDepth=[int]$script:TempDepth
            $leftPtr=Get-TempSlotPosition -Depth $baseDepth
            $leftLen=Get-TempSlotPosition -Depth ($baseDepth+1)
            $rightPtr=Get-TempSlotPosition -Depth ($baseDepth+2)
            $rightLen=Get-TempSlotPosition -Depth ($baseDepth+3)
            $totalLen=Get-TempSlotPosition -Depth ($baseDepth+4)
            $sizeSlot=Get-TempSlotPosition -Depth ($baseDepth+5)
            $destSlot=Get-TempSlotPosition -Depth ($baseDepth+6)
            $script:TempDepth=$baseDepth+7
            Emit-StringExpression -Node $Node.Left
            Emit-StoreRaxFrame -SlotPosition $leftPtr
            Emit-StoreEdxFrame -SlotPosition $leftLen
            Emit-StringExpression -Node $Node.Right
            Emit-StoreRaxFrame -SlotPosition $rightPtr
            Emit-StoreEdxFrame -SlotPosition $rightLen
            Emit-LoadEaxFrame -SlotPosition $leftLen
            Emit-Bytes -Bytes ([byte[]]@(0x03,0x85))
            Emit-I32 -Value (Get-FrameDisp -SlotPosition $rightLen)
            Emit-JumpConditional -ConditionCode 0x80 -Label '__runtime_fail'
            Emit-StoreEaxFrame -SlotPosition $totalLen
            Emit-Bytes -Bytes ([byte[]]@(0x83,0xC0,0x01))
            Emit-JumpConditional -ConditionCode 0x82 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x89,0xC0))
            Emit-StoreRaxFrame -SlotPosition $sizeSlot
            Emit-HeapBufferAllocation -ByteCountSlot $sizeSlot
            Emit-StoreRaxFrame -SlotPosition $destSlot
            Emit-LoadRcxFrame -SlotPosition $destSlot
            Emit-LoadRdxFrame -SlotPosition $leftPtr
            Emit-LoadEaxFrame -SlotPosition $leftLen
            Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC0))
            Emit-Win64CallIat -TargetRva ([UInt32]0x3198)
            Emit-LoadRaxFrame -SlotPosition $destSlot
            Emit-LoadEdxFrame -SlotPosition $leftLen
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xD2,0x48,0x01,0xC2,0x48,0x89,0xD1))
            Emit-LoadRdxFrame -SlotPosition $rightPtr
            Emit-LoadEaxFrame -SlotPosition $rightLen
            Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC0))
            Emit-Win64CallIat -TargetRva ([UInt32]0x3198)
            Emit-LoadRaxFrame -SlotPosition $destSlot
            Emit-LoadEdxFrame -SlotPosition $totalLen
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xD2,0x48,0x01,0xD0,0xC6,0x00,0x00))
            Emit-LoadRaxFrame -SlotPosition $destSlot
            Emit-LoadEdxFrame -SlotPosition $totalLen
            $script:TempDepth=$baseDepth
            return
        }
        'Substring' {
            $baseDepth=[int]$script:TempDepth
            $srcPtr=Get-TempSlotPosition -Depth $baseDepth
            $srcLen=Get-TempSlotPosition -Depth ($baseDepth+1)
            $startSlot=Get-TempSlotPosition -Depth ($baseDepth+2)
            $countSlot=Get-TempSlotPosition -Depth ($baseDepth+3)
            $sizeSlot=Get-TempSlotPosition -Depth ($baseDepth+4)
            $destSlot=Get-TempSlotPosition -Depth ($baseDepth+5)
            $script:TempDepth=$baseDepth+6
            Emit-StringExpression -Node $Node.Arguments[0]
            Emit-StoreRaxFrame -SlotPosition $srcPtr
            Emit-StoreEdxFrame -SlotPosition $srcLen
            Emit-IntegerExpression -Node $Node.Arguments[1]
            $startInfo=Get-PrimitiveTypeInfo -Type $Node.Arguments[1].Type
            if($startInfo.Signed){Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0));Emit-JumpConditional -ConditionCode 0x88 -Label '__runtime_fail'}
            Emit-StoreEaxFrame -SlotPosition $startSlot
            Emit-IntegerExpression -Node $Node.Arguments[2]
            $countInfo=Get-PrimitiveTypeInfo -Type $Node.Arguments[2].Type
            if($countInfo.Signed){Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0));Emit-JumpConditional -ConditionCode 0x88 -Label '__runtime_fail'}
            Emit-StoreEaxFrame -SlotPosition $countSlot
            Emit-LoadEaxFrame -SlotPosition $startSlot
            Emit-Bytes -Bytes ([byte[]]@(0x03,0x85))
            Emit-I32 -Value (Get-FrameDisp -SlotPosition $countSlot)
            Emit-JumpConditional -ConditionCode 0x80 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x3B,0x85))
            Emit-I32 -Value (Get-FrameDisp -SlotPosition $srcLen)
            Emit-JumpConditional -ConditionCode 0x87 -Label '__runtime_fail'
            Emit-LoadEaxFrame -SlotPosition $countSlot
            Emit-Bytes -Bytes ([byte[]]@(0x83,0xC0,0x01))
            Emit-JumpConditional -ConditionCode 0x82 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x89,0xC0))
            Emit-StoreRaxFrame -SlotPosition $sizeSlot
            Emit-HeapBufferAllocation -ByteCountSlot $sizeSlot
            Emit-StoreRaxFrame -SlotPosition $destSlot
            Emit-LoadRaxFrame -SlotPosition $srcPtr
            Emit-LoadEdxFrame -SlotPosition $startSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xD2,0x48,0x01,0xC2,0x48,0x89,0xD2))
            Emit-LoadRcxFrame -SlotPosition $destSlot
            Emit-LoadEaxFrame -SlotPosition $countSlot
            Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC0))
            Emit-Win64CallIat -TargetRva ([UInt32]0x3198)
            Emit-LoadRaxFrame -SlotPosition $destSlot
            Emit-LoadEdxFrame -SlotPosition $countSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xD2,0x48,0x01,0xD0,0xC6,0x00,0x00))
            Emit-LoadRaxFrame -SlotPosition $destSlot
            Emit-LoadEdxFrame -SlotPosition $countSlot
            $script:TempDepth=$baseDepth
            return
        }
        default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Internal code-generation error: unsupported string expression node.' }
    }
}
function Emit-WriteCall {
    Emit-LoadRcxFrame -SlotPosition 0x78; Emit-LeaR9Frame -SlotPosition 0x70
    Emit-Win64CallIat -TargetRva ([UInt32]0x3078) -StackArguments @(
        @{ Kind = 'Immediate'; Value = 0 }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
}
function Emit-PrintString {
    param([object] $Node)
    Emit-StringExpression -Node $Node; Emit-Bytes -Bytes ([byte[]]@(0x41, 0x89, 0xD0)); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC2)); Emit-WriteCall
    $newlineItem = Register-DataConstant -Value "`r`n"; Emit-DataAddress -DataItem $newlineItem; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC2)); Emit-Bytes -Bytes ([byte[]]@(0x41, 0xB8, 0x02, 0x00, 0x00, 0x00)); Emit-WriteCall
}
function Emit-PrintInteger {
    param([object] $Node)
    $info = Get-PrimitiveTypeInfo -Type $Node.Type
    if ($null -eq $info) { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'print expects a numeric primitive or Boolean value.' }
    Emit-IntegerExpression -Node $Node
    $isSigned64 = ($info.Size -eq 8 -and $info.Signed)
    if ($isSigned64) {
        # wsprintfA's signed I64 format path is not consistently implemented across
        # Windows versions. Convert a signed value to its unsigned magnitude and
        # prepend the sign ourselves, including the Int64.MinValue bit pattern.
        $positiveLabel = New-UniqueLabel -Prefix 'print_i64_positive'
        $magnitudeReady = New-UniqueLabel -Prefix 'print_i64_magnitude'
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0)) # test rax,rax
        Emit-JumpConditional -ConditionCode 0x89 -Label $positiveLabel # jns
        Emit-Bytes -Bytes ([byte[]]@(0xC7,0x85))
        Emit-I32 -Value (Get-FrameDisp -SlotPosition 0x68)
        Emit-I32 -Value 1 # sign flag; preserve RAX before negation
        Emit-Bytes -Bytes ([byte[]]@(0x48,0xF7,0xD8)) # neg rax; Int64.MinValue remains unsigned magnitude 0x8000...
        Emit-Jump -Label $magnitudeReady
        Mark-CodeLabel -Label $positiveLabel
        Emit-Bytes -Bytes ([byte[]]@(0xC7,0x85))
        Emit-I32 -Value (Get-FrameDisp -SlotPosition 0x68)
        Emit-I32 -Value 0 # sign flag; preserve positive RAX
        Mark-CodeLabel -Label $magnitudeReady
        Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC0)) # R8 = magnitude
        $formatItem = Register-DataConstant -Value '%I64u'
        Emit-LeaRcxFrame -SlotPosition 0x30
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC1,0x01)) # write digits at buffer + 1
        Emit-DataAddress -DataItem $formatItem
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2))
        Emit-CallIat -TargetRva ([UInt32]0x3090)
        Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
        Emit-JumpConditional -ConditionCode 0x8E -Label '__runtime_fail'
        Emit-StoreEaxFrame -SlotPosition 0x74
        $noSignLabel = New-UniqueLabel -Prefix 'print_i64_no_sign'
        Emit-LoadEaxFrame -SlotPosition 0x68
        Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
        Emit-JumpConditional -ConditionCode 0x84 -Label $noSignLabel
        Emit-LeaRaxFrame -SlotPosition 0x30
        Emit-Bytes -Bytes ([byte[]]@(0xC6,0x00,0x2D)) # buffer[0] = '-'
        Emit-StoreRaxFrame -SlotPosition 0x60
        Emit-LoadEaxFrame -SlotPosition 0x74
        Emit-Bytes -Bytes ([byte[]]@(0xFF,0xC0))
        Emit-StoreEaxFrame -SlotPosition 0x74
        $signedDoneLabel = New-UniqueLabel -Prefix 'print_i64_sign_done'
        Emit-Jump -Label $signedDoneLabel
        Mark-CodeLabel -Label $noSignLabel
        Emit-LeaRaxFrame -SlotPosition 0x30
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC0,0x01))
        Emit-StoreRaxFrame -SlotPosition 0x60
        Mark-CodeLabel -Label $signedDoneLabel
    } else {
        if ($info.Size -eq 8) {
            $formatText = '%I64u'
            Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC0)) # R8 = RAX
        } else {
            $formatText = if ($info.Boolean -or $info.Signed) { '%d' } else { '%u' }
            Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC0)) # R8D = EAX
        }
        $formatItem = Register-DataConstant -Value $formatText
        Emit-LeaRcxFrame -SlotPosition 0x30
        Emit-DataAddress -DataItem $formatItem
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2))
        Emit-CallIat -TargetRva ([UInt32]0x3090)
        Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
        Emit-JumpConditional -ConditionCode 0x8E -Label '__runtime_fail'
        Emit-StoreEaxFrame -SlotPosition 0x74
        Emit-LeaRaxFrame -SlotPosition 0x30
        Emit-StoreRaxFrame -SlotPosition 0x60
    }
    # Append CR/LF to the rendered byte sequence and write exactly length + 2 bytes.
    Emit-LoadRaxFrame -SlotPosition 0x60
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2))
    Emit-LoadEaxFrame -SlotPosition 0x74
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xC0,0x48,0x01,0xC2))
    Emit-Bytes -Bytes ([byte[]]@(0xC6,0x02,0x0D,0xC6,0x42,0x01,0x0A))
    Emit-LoadRcxFrame -SlotPosition 0x78
    Emit-LoadRdxFrame -SlotPosition 0x60
    Emit-LoadEaxFrame -SlotPosition 0x74
    Emit-Bytes -Bytes ([byte[]]@(0x83,0xC0,0x02,0x41,0x89,0xC0))
    Emit-LeaR9Frame -SlotPosition 0x70
    Emit-Win64CallIat -TargetRva ([UInt32]0x3078) -StackArguments @(
        @{ Kind = 'Immediate'; Value = 0 }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
}
function Emit-Statement {
    param([object] $Statement)
    switch ($Statement.Kind) {
        'Let' {
            $slot = 0x80 + ([int]$Statement.Slot * 16)
            $destination=New-AstNode -Kind 'Variable' -Type $Statement.Type -Name $Statement.Name -Slot $Statement.Slot -ByReference $false -Line $Statement.Line -Column $Statement.Column
            if(Test-StructType -Type $Statement.Type){
                if($Statement.Expression.Kind -eq 'StructLiteral'){Emit-StructInitialize -Target $destination -Literal $Statement.Expression}
                elseif($Statement.Expression.Kind -eq 'Call' -and (Test-StructType -Type $Statement.Expression.Type)){Emit-StructCallToDestination -Node $Statement.Expression -Destination $destination}
                elseif(Test-StructLValue -Node $Statement.Expression){Emit-StructCopy -Destination $destination -Source $Statement.Expression -Type $Statement.Type}
                else{Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message 'Invalid struct initializer.'}
                return
            }
            if((Test-SliceType -Type $Statement.Type) -and $Statement.Expression.Kind -eq 'Call'){
                Emit-SliceCallToDestination -Node $Statement.Expression -Destination $destination
                return
            }
            if(Test-DescriptorType -Type $Statement.Type){
                Emit-DescriptorExpression -Node $Statement.Expression
                Emit-StoreRaxFrame -SlotPosition $slot
                Emit-StoreEdxFrame -SlotPosition ($slot+8)
                return
            }
            if(Test-PointerType -Type $Statement.Type){
                Emit-IntegerExpression -Node $Statement.Expression
                Emit-StoreRaxFrame -SlotPosition $slot
                return
            }
            if ((Test-NumericType -Type $Statement.Type) -or $Statement.Type -eq 'Boolean') {
                Emit-IntegerExpression -Node $Statement.Expression
                $info = Get-PrimitiveTypeInfo -Type $Statement.Type
                if ($info.Size -eq 8) { Emit-StoreRaxFrame -SlotPosition $slot } else { Emit-StoreEaxFrame -SlotPosition $slot }
            } else {
                Emit-StringExpression -Node $Statement.Expression
                Emit-StoreRaxFrame -SlotPosition $slot
                Emit-StoreEdxFrame -SlotPosition ($slot + 8)
            }
            return
        }
        'LValueAssign' {
            $target=$Statement.Target
            if(Test-StructType -Type $Statement.Type){
                if($Statement.Expression.Kind -eq 'StructLiteral'){Emit-StructInitialize -Target $target -Literal $Statement.Expression}
                elseif($Statement.Expression.Kind -eq 'Call' -and (Test-StructType -Type $Statement.Expression.Type)){Emit-StructCallToDestination -Node $Statement.Expression -Destination $target}
                else{Emit-StructCopy -Destination $target -Source $Statement.Expression -Type $Statement.Type}
            }else{
                $valueSlot=Get-TempSlotPosition -Depth $script:TempDepth
                Emit-IntegerExpression -Node $Statement.Expression
                Emit-StoreRaxFrame -SlotPosition $valueSlot
                Emit-LValueAddress -Node $target
                Emit-StorePrimitiveAtAddress -Type $Statement.Type -ValueSlot $valueSlot
            }
            return
        }
        'IndexAssign' { Emit-ArrayIndexAssignment -Statement $Statement; return }
        'StructFieldAssign' {$target=$Statement.IndexExpression;if(Test-StructType -Type $Statement.Type){if($Statement.Expression.Kind -eq 'StructLiteral'){Emit-StructInitialize -Target $target -Literal $Statement.Expression}elseif($Statement.Expression.Kind -eq 'Call' -and (Test-StructType -Type $Statement.Expression.Type)){Emit-StructCallToDestination -Node $Statement.Expression -Destination $target}else{Emit-StructCopy -Destination $target -Source $Statement.Expression -Type $Statement.Type}}else{$temp=Get-TempSlotPosition -Depth $script:TempDepth;Emit-IntegerExpression -Node $Statement.Expression;Emit-StoreRaxFrame -SlotPosition $temp;Emit-StoreRaxAtStructAddress -Target $target -Type $Statement.Type -ValueTempPosition $temp};return}
        'Assign' {
            $slot = 0x80 + ([int]$Statement.Slot * 16)
            $destination=New-AstNode -Kind 'Variable' -Type $Statement.Type -Name $Statement.Name -Slot $Statement.Slot -ByReference $false -Line $Statement.Line -Column $Statement.Column
            if(Test-StructType -Type $Statement.Type){
                if($Statement.Expression.Kind -eq 'StructLiteral'){Emit-StructInitialize -Target $destination -Literal $Statement.Expression}
                elseif($Statement.Expression.Kind -eq 'Call' -and (Test-StructType -Type $Statement.Expression.Type)){Emit-StructCallToDestination -Node $Statement.Expression -Destination $destination}
                else{Emit-StructCopy -Destination $destination -Source $Statement.Expression -Type $Statement.Type}
                return
            }
            if((Test-SliceType -Type $Statement.Type) -and $Statement.Expression.Kind -eq 'Call'){
                Emit-SliceCallToDestination -Node $Statement.Expression -Destination $destination
                return
            }
            if(Test-DescriptorType -Type $Statement.Type){
                Emit-DescriptorExpression -Node $Statement.Expression
                Emit-StoreRaxFrame -SlotPosition $slot
                Emit-StoreEdxFrame -SlotPosition ($slot+8)
                return
            }
            if(Test-PointerType -Type $Statement.Type){
                Emit-IntegerExpression -Node $Statement.Expression
                Emit-StoreRaxFrame -SlotPosition $slot
                return
            }
            if ((Test-NumericType -Type $Statement.Type) -or $Statement.Type -eq 'Boolean') {
                Emit-IntegerExpression -Node $Statement.Expression
                $info = Get-PrimitiveTypeInfo -Type $Statement.Type
                if ($info.Size -eq 8) { Emit-StoreRaxFrame -SlotPosition $slot } else { Emit-StoreEaxFrame -SlotPosition $slot }
            } else {
                Emit-StringExpression -Node $Statement.Expression
                Emit-StoreRaxFrame -SlotPosition $slot
                Emit-StoreEdxFrame -SlotPosition ($slot + 8)
            }
            return
        }
        'Print' { if ($Statement.Expression.Type -eq 'String') { Emit-PrintString -Node $Statement.Expression } else { Emit-PrintInteger -Node $Statement.Expression }; return }
        'Return' {
            if(Test-StructType -Type $Statement.Expression.Type){Emit-StructReturn -Source $Statement.Expression -Type $Statement.Expression.Type}
            elseif(Test-SliceType -Type $Statement.Expression.Type){Emit-SliceReturn -Source $Statement.Expression}
            else{Emit-IntegerExpression -Node $Statement.Expression}
            if ([string]::IsNullOrEmpty([string]$script:ActiveFunctionEpilogueLabel)) { throw 'Internal code-generation error: nested return has no active function epilogue.' }
            Emit-Jump -Label $script:ActiveFunctionEpilogueLabel
            return
        }
        'Break' {
            if ($script:EmitLoopStack.Count -le 0) { throw 'Internal code-generation error: break has no active loop target.' }
            Emit-Jump -Label $script:EmitLoopStack[$script:EmitLoopStack.Count - 1].Done
            return
        }
        'Continue' {
            if ($script:EmitLoopStack.Count -le 0) { throw 'Internal code-generation error: continue has no active loop target.' }
            Emit-Jump -Label $script:EmitLoopStack[$script:EmitLoopStack.Count - 1].Start
            return
        }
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
            $loopStart = New-UniqueLabel -Prefix 'while_condition'
            $loopDone = New-UniqueLabel -Prefix 'while_exit'
            Mark-CodeLabel -Label $loopStart
            Emit-IntegerExpression -Node $Statement.Expression
            Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0))
            Emit-JumpConditional -ConditionCode 0x84 -Label $loopDone
            $script:EmitLoopStack.Add([pscustomobject]@{ Start = $loopStart; Done = $loopDone })
            try { foreach ($child in $Statement.Statements) { Emit-Statement -Statement $child } }
            finally { $script:EmitLoopStack.RemoveAt($script:EmitLoopStack.Count - 1) }
            Emit-Jump -Label $loopStart
            Mark-CodeLabel -Label $loopDone
            return
        }
        default { Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message ("Unsupported statement kind '{0}'." -f $Statement.Kind) }
    }
}
function Set-FrameSize {
    param([object] $Context, [int] $NodeCount)
    $Context.TempSlots = [Math]::Max(8, ($NodeCount + 8))
    $Context.ScratchPosition = [int](0x80 + ([int]$Context.SlotCount * 16) + ([int]$Context.TempSlots * 16))
    $required = [int]($Context.ScratchPosition + 0x1010)
    $Context.FrameSize = Align-Up -Value $required -Alignment 0x10
    if ($Context.FrameSize -gt 0x100000) { throw "Function or main frame is too large: $($Context.FrameSize) bytes." }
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
    $prologueStart = $script:Code.Count
    Emit-Bytes -Bytes ([byte[]]@(0x55, 0x48, 0x89, 0xE5)) # push rbp; mov rbp,rsp
    Emit-StackProbe -FrameSize ([int]$Context.FrameSize)
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x81, 0xEC)); Emit-I32 -Value $Context.FrameSize # sub rsp,imm32
    $Context.PrologueSize = [int]($script:Code.Count - $prologueStart)
    $Context.StackAllocCodeOffset = $Context.PrologueSize
    if ($Context.PrologueSize -gt 255) { throw "Generated unwind prologue exceeds 255 bytes: $($Context.PrologueSize)." }
    if ($null -ne $Function) {
        if ($Function.Parameters.Count -gt 16) {
            throw "Function '$($Function.Name)' exceeds the supported Windows x64 integer-argument limit of 16."
        }

        $abiShift=if((Test-StructType -Type $Function.ReturnType) -or (Test-SliceType -Type $Function.ReturnType)){1}else{0}
        if($abiShift -eq 1){Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0x8D));Emit-I32 -Value (Get-FrameDisp -SlotPosition 0x80)}
        for($i=0;$i -lt $Function.Parameters.Count;$i++){
            $abiIndex=$i+$abiShift
            $slotPosition=0x80+(($i+$abiShift)*16)
            $parameterType=[string]$Function.Parameters[$i].Type
            $parameterInfo=Get-PrimitiveTypeInfo -Type $parameterType
            $isQword=($null -ne $parameterInfo -and $parameterInfo.Size -eq 8) -or (Test-StructType -Type $parameterType) -or (Test-PointerType -Type $parameterType) -or (Test-DescriptorType -Type $parameterType)
            if($abiIndex -lt 4){
                if($isQword){
                    switch($abiIndex){
                        0 {Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0x8D));Emit-I32 -Value (Get-FrameDisp -SlotPosition $slotPosition)}
                        1 {Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0x95));Emit-I32 -Value (Get-FrameDisp -SlotPosition $slotPosition)}
                        2 {Emit-Bytes -Bytes ([byte[]]@(0x4C,0x89,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition $slotPosition)}
                        3 {Emit-Bytes -Bytes ([byte[]]@(0x4C,0x89,0x8D));Emit-I32 -Value (Get-FrameDisp -SlotPosition $slotPosition)}
                    }
                }else{
                    switch($abiIndex){
                        0 {Emit-StoreEcxFrame -SlotPosition $slotPosition}
                        1 {Emit-StoreEdxFrame -SlotPosition $slotPosition}
                        2 {Emit-StoreR8dFrame -SlotPosition $slotPosition}
                        3 {Emit-StoreR9dFrame -SlotPosition $slotPosition}
                    }
                }
            }else{
                $incomingOffset=0x30+(($abiIndex-4)*8)
                if($isQword){Emit-Bytes -Bytes ([byte[]]@(0x48,0x8B,0x85));Emit-I32 -Value $incomingOffset;Emit-StoreRaxFrame -SlotPosition $slotPosition}
                else{Emit-Bytes -Bytes ([byte[]]@(0x8B,0x85));Emit-I32 -Value $incomingOffset;Emit-StoreEaxFrame -SlotPosition $slotPosition}
            }
        }
    }
    Emit-Bytes -Bytes ([byte[]]@(0xB9, 0xF5, 0xFF, 0xFF, 0xFF, 0x48, 0x83, 0xEC, 0x20)); Emit-CallIat -TargetRva ([UInt32]0x3070); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x20))
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xF8, 0xFF)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
    Emit-StoreRaxFrame -SlotPosition 0x78
}
function New-UnwindInfoBytes {
    param([object] $Context)
    $frameSize = [int]$Context.FrameSize
    if ($frameSize -lt 0x1000 -or ($frameSize % 16) -ne 0) { throw "Unwind metadata received an invalid frame size: $frameSize." }
    $allocInfo = if ($frameSize -le 0x7FFF8) { 0 } else { 1 }
    $countOfCodes = if ($allocInfo -eq 0) { 4 } else { 5 }
    $bytes = [System.Collections.Generic.List[byte]]::new()
    $bytes.Add([byte]1) # version 1, flags 0
    $bytes.Add([byte]$Context.PrologueSize)
    $bytes.Add([byte]$countOfCodes)
    $bytes.Add([byte]0x05) # frame register RBP, frame offset 0
    $bytes.Add([byte]$Context.StackAllocCodeOffset)
    $bytes.Add([byte](($allocInfo -shl 4) -bor 0x01)) # UWOP_ALLOC_LARGE
    if ($allocInfo -eq 0) {
        $scaledSize = [UInt16]($frameSize / 8)
        $bytes.AddRange([BitConverter]::GetBytes($scaledSize))
    } else {
        $bytes.AddRange([BitConverter]::GetBytes([UInt32]$frameSize))
    }
    $bytes.Add([byte]4); $bytes.Add([byte]0x03) # UWOP_SET_FPREG
    $bytes.Add([byte]1); $bytes.Add([byte]0x50) # UWOP_PUSH_NONVOL RBP
    if (($countOfCodes % 2) -ne 0) { $bytes.Add([byte]0); $bytes.Add([byte]0) }
    return ,$bytes.ToArray()
}
function Emit-Epilogue { Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8D, 0x65, 0x00, 0x5D, 0xC3)) } # lea rsp,[rbp+0]; pop rbp; ret (legal x64 epilogue)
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



function Get-IRSlotPosition {
 param([object]$Value)
 if($null -eq $Value){throw 'IR selector received a null virtual-register value.'}
 $idProperty=$Value.PSObject.Properties['Id']
 if($null -ne $idProperty){$id=[string]$idProperty.Value}
 else{
  $resultProperty=$Value.PSObject.Properties['Result']
  if($null -eq $resultProperty -or $null -eq $resultProperty.Value){throw 'IR selector slot lookup requires a value Id or an instruction Result.'}
  $id=[string]$resultProperty.Value
 }
 if(-not $script:IRCurrentRegisterSlots.ContainsKey($id)){throw "IR selector has no spill/local slot for $id."}
 return [int]$script:IRCurrentRegisterSlots[$id].SlotPosition
}
function Get-IRDefinition {
 param([object]$Value)
 $id=[string]$Value.Id
 if(-not $script:IRCurrentDefinitions.ContainsKey($id)){throw "IR selector has no definition for $id."}
 return $script:IRCurrentDefinitions[$id]
}
function Get-IRLocalSlot {
 param([int]$Slot)
 $key=[string]$Slot
 if(-not $script:IRCurrentLocalSlots.ContainsKey($key)){throw "IR selector has no local slot $Slot in $($script:IRCurrentFunction.Name)."}
 return $script:IRCurrentLocalSlots[$key]
}
function Get-IRTypeSize {
 param([string]$Type)
 $info=Get-LanguageTypeInfo -Type $Type
 if($null -eq $info){throw "IR selector does not support type '$Type'."}
 return [int]$info.Size
}
function Test-IRFatValueType {
 param([string]$Type)
 return ($Type -ceq 'String' -or (Test-DescriptorType -Type $Type))
}
function Emit-IRLoadValueRax {
 param([object]$Value)
 $definition=Get-IRDefinition -Value $Value
 # Alloca produces an address-valued Ptr<T>, not the bytes stored at that local.
 # Reusing the address selector is essential for &local, typed pointer call
 # arguments, and Ptr<Struct> field access; loading the slot contents here
 # would turn a stack address into an arbitrary pointer value.
 if([string]$definition.Op -ceq 'Alloca'){
  Emit-IRAddressRax -Value $Value
  return
 }
 $slot=Get-IRSlotPosition -Value $Value
 $type=[string]$Value.Type
 if(Test-StructType -Type $type){Emit-LeaRaxFrame -SlotPosition $slot}
 else{Emit-LoadRaxFrame -SlotPosition $slot;$primitive=Get-PrimitiveTypeInfo -Type $type;if($null -ne $primitive -and -not [bool]$primitive.Boolean -and [int]$primitive.Size -lt 8){Emit-NormalizePrimitiveEax -Type $type;Emit-ExtendPrimitiveToRax -Type $type}}
}
function Emit-IRLoadDescriptor {
 param([object]$Value)
 $slot=Get-IRSlotPosition -Value $Value
 Emit-LoadRaxFrame -SlotPosition $slot
 Emit-LoadEdxFrame -SlotPosition ($slot+8)
}
function Emit-IRSaveResult {
 param([object]$Instruction)
 $slot=Get-IRSlotPosition -Value $Instruction
 if(Test-IRFatValueType -Type ([string]$Instruction.Type)){
  Emit-StoreRaxFrame -SlotPosition $slot
  Emit-StoreEdxFrame -SlotPosition ($slot+8)
 }else{
  Emit-StoreRaxFrame -SlotPosition $slot
 }
}
function Emit-IRAddressRax {
 param([object]$Value)
 $definition=Get-IRDefinition -Value $Value
 if([string]$definition.Op -ceq 'Alloca'){
  $local=Get-IRLocalSlot -Slot ([int]$definition.Metadata.Slot)
  if([string]$local.StorageMode -ceq 'IndirectParameter'){Emit-LoadRaxFrame -SlotPosition ([int]$local.SlotPosition)}
  else{Emit-LeaRaxFrame -SlotPosition ([int]$local.SlotPosition)}
  return
 }
 Emit-IRLoadValueRax -Value $Value
}
function Emit-IRCopyMemory {
 param([int]$DestinationTemp,[int]$SourceTemp,[int]$Size)
 if($Size -le 0){throw "IR memory copy size must be positive: $Size."}
 Emit-LoadRcxFrame -SlotPosition $DestinationTemp
 Emit-LoadRdxFrame -SlotPosition $SourceTemp
 Emit-Bytes -Bytes ([byte[]]@(0x41,0xB8));Emit-I32 -Value $Size
 Emit-Win64CallIat -TargetRva ([UInt32]0x3198)
}
function Emit-IRCopyValueToAddress {
 param([object]$Value,[int]$DestinationTemp)
 $type=[string]$Value.Type
 if(Test-StructType -Type $type){
  $sourceTemp=Get-TempSlotPosition -Depth $script:TempDepth
  $script:TempDepth++
  Emit-LeaRaxFrame -SlotPosition (Get-IRSlotPosition -Value $Value)
  Emit-StoreRaxFrame -SlotPosition $sourceTemp
  Emit-IRCopyMemory -DestinationTemp $DestinationTemp -SourceTemp $sourceTemp -Size (Get-IRTypeSize -Type $type)
  $script:TempDepth--
  return
 }
 if(Test-IRFatValueType -Type $type){
  $sourceSlot=Get-IRSlotPosition -Value $Value
  Emit-LoadRaxFrame -SlotPosition $sourceSlot
  Emit-LoadRcxFrame -SlotPosition $DestinationTemp
  Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0x01))
  Emit-LoadEdxFrame -SlotPosition ($sourceSlot+8)
  Emit-Bytes -Bytes ([byte[]]@(0x89,0x51,0x08))
  return
 }
 if(Test-PointerType -Type $type){
  $definition=Get-IRDefinition -Value $Value
  if([string]$definition.Op -ceq 'Alloca'){
   # An Alloca virtual register carries the address itself. Do not load the
   # bytes at that address and accidentally store them as a pointer.
   Emit-IRAddressRax -Value $Value
   Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC2)) # R10 = source address
   Emit-LoadRaxFrame -SlotPosition $DestinationTemp
   Emit-Bytes -Bytes ([byte[]]@(0x4C,0x89,0x10)) # [destination] = R10
  }else{
   $valueSlot=Get-IRSlotPosition -Value $Value
   Emit-LoadRaxFrame -SlotPosition $DestinationTemp
   Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC2))
   Emit-LoadRaxFrame -SlotPosition $valueSlot
   Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0x02))
  }
  return
 }
 Emit-LoadRaxFrame -SlotPosition $DestinationTemp
 Emit-StorePrimitiveAtAddress -Type $type -ValueSlot (Get-IRSlotPosition -Value $Value)
}
function Emit-IRLoadFromAddress {
 param([object]$Instruction,[int]$AddressTemp)
 $type=[string]$Instruction.Type
 $dest=Get-IRSlotPosition -Value $Instruction
 if(Test-StructType -Type $type){
  $base=[int]$script:TempDepth
  $sourceTemp=Get-TempSlotPosition -Depth $base
  $destTemp=Get-TempSlotPosition -Depth ($base+1)
  $script:TempDepth=$base+2
  Emit-LoadRaxFrame -SlotPosition $AddressTemp
  Emit-StoreRaxFrame -SlotPosition $sourceTemp
  Emit-LeaRaxFrame -SlotPosition $dest
  Emit-StoreRaxFrame -SlotPosition $destTemp
  Emit-IRCopyMemory -DestinationTemp $destTemp -SourceTemp $sourceTemp -Size (Get-IRTypeSize -Type $type)
  $script:TempDepth=$base
  return
 }
 if(Test-IRFatValueType -Type $type){
  Emit-LoadRaxFrame -SlotPosition $AddressTemp
  Emit-Bytes -Bytes ([byte[]]@(0x48,0x8B,0x00))
  Emit-StoreRaxFrame -SlotPosition $dest
  Emit-LoadRaxFrame -SlotPosition $AddressTemp
  Emit-Bytes -Bytes ([byte[]]@(0x8B,0x50,0x08))
  Emit-StoreEdxFrame -SlotPosition ($dest+8)
  return
 }
 Emit-LoadRaxFrame -SlotPosition $AddressTemp
 if(Test-PointerType -Type $type){Emit-Bytes -Bytes ([byte[]]@(0x48,0x8B,0x00));Emit-StoreRaxFrame -SlotPosition $dest;return}
 Emit-LoadPrimitiveAtAddress -Type $type
 Emit-StoreRaxFrame -SlotPosition $dest
}
function Emit-IRStoreInstruction {
 param([object]$Instruction)
 $operands=@($Instruction.Operands)
 if($operands.Count -ne 2){throw 'IR Store selector requires exactly two operands.'}
 # The entry Store for an indirect struct parameter initializes an alias,
 # not a new aggregate object. The prologue already preserved the caller's
 # object address in the parameter slot; copying the Param pointer as bytes
 # would overwrite the first eight bytes of the caller's struct.
 if($null -ne $Instruction.Metadata.PSObject.Properties['ParameterSlot']){
  $destinationDefinition=Get-IRDefinition -Value $operands[0]
  $sourceDefinition=Get-IRDefinition -Value $operands[1]
  if([string]$destinationDefinition.Op -ceq 'Alloca' -and [string]$sourceDefinition.Op -ceq 'Param'){
   $local=Get-IRLocalSlot -Slot ([int]$destinationDefinition.Metadata.Slot)
   if([string]$local.StorageMode -ceq 'IndirectParameter' -and (Test-StructType -Type ([string]$local.Type))){return}
  }
 }
 $base=[int]$script:TempDepth
 $destTemp=Get-TempSlotPosition -Depth $base
 $script:TempDepth=$base+1
 Emit-IRAddressRax -Value $operands[0]
 Emit-StoreRaxFrame -SlotPosition $destTemp
 Emit-IRCopyValueToAddress -Value $operands[1] -DestinationTemp $destTemp
 $script:TempDepth=$base
}
function Emit-IRZeroAggregate {
 param([int]$SlotPosition,[int]$Size)
 $offset=0;$remaining=$Size
 while($remaining -ge 4){
  Emit-Bytes -Bytes ([byte[]]@(0xC7,0x85))
  Emit-I32 -Value (Get-FrameDisp -SlotPosition ($SlotPosition+$offset))
  Emit-I32 -Value 0
  $offset+=4;$remaining-=4
 }
 if($remaining -ge 2){
  Emit-Bytes -Bytes ([byte[]]@(0x66,0xC7,0x85))
  Emit-I32 -Value (Get-FrameDisp -SlotPosition ($SlotPosition+$offset))
  Emit-Bytes -Bytes ([byte[]]@(0,0))
  $offset+=2;$remaining-=2
 }
 if($remaining -eq 1){
  Emit-Bytes -Bytes ([byte[]]@(0xC6,0x85))
  Emit-I32 -Value (Get-FrameDisp -SlotPosition ($SlotPosition+$offset))
  Emit-Bytes -Bytes ([byte[]]@(0))
 }
}
function Emit-IRAggregateInit {
 param([object]$Instruction)
 $type=[string]$Instruction.Type;$layout=$script:StructTypes[$type]
 if($null -eq $layout){throw "IR AggregateInit refers to unknown struct $type."}
 $dest=Get-IRSlotPosition -Value $Instruction
 Emit-IRZeroAggregate -SlotPosition $dest -Size ([int]$layout.Size)
 $fields=@($Instruction.Metadata.Fields);$values=@($Instruction.Operands)
 if($fields.Count -ne $values.Count){throw "IR AggregateInit field/operand count mismatch for $type."}
 for($i=0;$i -lt $fields.Count;$i++){
  $field=$fields[$i];$fieldType=[string]$field.Type;$value=$values[$i]
  $base=[int]$script:TempDepth;$destTemp=Get-TempSlotPosition -Depth $base
  $script:TempDepth=$base+1
  Emit-LeaRaxFrame -SlotPosition ($dest+[int]$field.Offset)
  Emit-StoreRaxFrame -SlotPosition $destTemp
  Emit-IRCopyValueToAddress -Value $value -DestinationTemp $destTemp
  $script:TempDepth=$base
 }
}
function Emit-IRConst {
 param([object]$Instruction)
 $type=[string]$Instruction.Type;$value=$Instruction.Metadata.Constant
 $slot=Get-IRSlotPosition -Value $Instruction
 if($type -ceq 'String'){
  $poolId=[string]$Instruction.Metadata.PoolId
  if(-not $script:IRDataByPool.ContainsKey($poolId)){throw "IR string constant references absent pool ID '$poolId'."}
  $item=$script:IRDataByPool[$poolId]
  Emit-DataAddress -DataItem $item
  Emit-Bytes -Bytes ([byte[]]@(0xBA))
  Emit-I32 -Value ([int]([System.Text.Encoding]::ASCII.GetByteCount([string]$item.Value)))
  Emit-StoreRaxFrame -SlotPosition $slot
  Emit-StoreEdxFrame -SlotPosition ($slot+8)
  return
 }
 if($type -ceq 'Boolean'){
  $n=[int]([bool]$value);Emit-Bytes -Bytes ([byte[]]@(0xB8));Emit-I32 -Value $n
  Emit-StoreRaxFrame -SlotPosition $slot;return
 }
 $info=Get-PrimitiveTypeInfo -Type $type
 if($type -ceq 'UInt64'){
  # Parse the unsigned domain without first narrowing through Int64.
  $u=[UInt64]::Parse([string]$value,[Globalization.NumberStyles]::Integer,[Globalization.CultureInfo]::InvariantCulture)
  Emit-Bytes -Bytes ([byte[]]@(0x48,0xB8));Emit-Bytes -Bytes ([BitConverter]::GetBytes([UInt64]$u))
 }else{
  if($null -eq $value){$n=[Int64]0}else{$n=[Int64]$value}
  if($type -eq 'Integer' -or ($null -ne $info -and $info.Size -le 4)){
   Emit-Bytes -Bytes ([byte[]]@(0xB8));Emit-I32 -Value $n
  }else{
   Emit-Bytes -Bytes ([byte[]]@(0x48,0xB8));Emit-Bytes -Bytes ([BitConverter]::GetBytes([Int64]$n))
  }
 }
 Emit-StoreRaxFrame -SlotPosition $slot
}
function Emit-IRParam {
 param([object]$Instruction)
 $index=[int]$Instruction.Metadata.Index
 $parameter=@($script:IRCurrentFunction.Parameters|Where-Object{[int]$_.Index -eq $index}|Select-Object -First 1)
 if($parameter.Count -ne 1){throw "IR Param selector cannot find parameter index $index."}
 $local=Get-IRLocalSlot -Slot ([int]$parameter[0].Slot)
 $sourceSlot=[int]$local.SlotPosition;$dest=Get-IRSlotPosition -Value $Instruction
 $type=[string]$Instruction.Type
 if([bool]$parameter[0].Indirect){
  if(Test-StructType -Type $type){
   # Sharnou internal struct parameters are by-reference. The incoming ABI
   # qword is the caller's object address; preserve it as the Param value.
   Emit-LoadRaxFrame -SlotPosition $sourceSlot
   Emit-StoreRaxFrame -SlotPosition $dest
   return
  }
  if(Test-IRFatValueType -Type $type){
   Emit-LoadRaxFrame -SlotPosition $sourceSlot
   Emit-Bytes -Bytes ([byte[]]@(0x48,0x8B,0x00))
   Emit-StoreRaxFrame -SlotPosition $dest
   Emit-LoadRaxFrame -SlotPosition $sourceSlot
   Emit-Bytes -Bytes ([byte[]]@(0x8B,0x50,0x08))
   Emit-StoreEdxFrame -SlotPosition ($dest+8)
   return
  }
 }
 Emit-LoadRaxFrame -SlotPosition $sourceSlot
 Emit-StoreRaxFrame -SlotPosition $dest
}
function Emit-IRAddressInstruction {
 param([object]$Instruction)
 $ops=@($Instruction.Operands);$slot=Get-IRSlotPosition -Value $Instruction
 switch([string]$Instruction.Op){
  'FieldAddr' {
   if($ops.Count -ne 1){throw 'IR FieldAddr requires one base pointer.'}
   Emit-IRAddressRax -Value $ops[0]
   $off=[int]$Instruction.Metadata.Offset
   if($off -ne 0){Emit-Bytes -Bytes ([byte[]]@(0x48,0x05));Emit-I32 -Value $off}
   Emit-StoreRaxFrame -SlotPosition $slot
  }
  'IndexAddr' {
   if($ops.Count -ne 2){throw 'IR IndexAddr requires a descriptor and index.'}
   $base=[int]$script:TempDepth;$ptr=Get-TempSlotPosition -Depth $base;$idx=Get-TempSlotPosition -Depth ($base+1)
   $script:TempDepth=$base+2
   Emit-IRLoadDescriptor -Value $ops[0]
   Emit-StoreRaxFrame -SlotPosition $ptr
   Emit-IRLoadCheckedIndex32 -Value $ops[1]
   Emit-StoreEaxFrame -SlotPosition $idx
   Emit-LoadRaxFrame -SlotPosition $ptr
   Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0x8D));Emit-I32 -Value (Get-FrameDisp -SlotPosition $idx)
   $elementSize=Get-IRTypeSize -Type ([string]$Instruction.Metadata.ElementType);if($elementSize -gt 1){Emit-Bytes -Bytes ([byte[]]@(0x48,0x69,0xC9));Emit-I32 -Value $elementSize}
   Emit-Bytes -Bytes ([byte[]]@(0x48,0x01,0xC8))
   Emit-StoreRaxFrame -SlotPosition $slot
   $script:TempDepth=$base
  }
 }
}
function Emit-IRBinary {
 param([object]$Instruction)
 $ops=@($Instruction.Operands);$type=[string]$Instruction.Type;$info=Get-PrimitiveTypeInfo -Type $type
 if($ops.Count -ne 2 -or $null -eq $info){throw "IR $($Instruction.Op) selector requires two numeric operands."}
 $base=[int]$script:TempDepth;$left=Get-TempSlotPosition -Depth $base
 $script:TempDepth=$base+1
 Emit-IRLoadValueRax -Value $ops[0];Emit-StoreRaxFrame -SlotPosition $left
 Emit-IRLoadValueRax -Value $ops[1]
 if($info.Size -eq 8){Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2));Emit-LoadRaxFrame -SlotPosition $left}
 else{Emit-Bytes -Bytes ([byte[]]@(0x89,0xC1));Emit-LoadEaxFrame -SlotPosition $left}
 switch([string]$Instruction.Op){
  'Add' {if($info.Size -eq 8){Emit-Bytes -Bytes ([byte[]]@(0x48,0x01,0xD0))}else{Emit-Bytes -Bytes ([byte[]]@(0x01,0xC8))};if($type -ceq 'Integer'){Emit-JumpConditional -ConditionCode 0x80 -Label '__runtime_fail'}}
  'Subtract' {if($info.Size -eq 8){Emit-Bytes -Bytes ([byte[]]@(0x48,0x29,0xD0))}else{Emit-Bytes -Bytes ([byte[]]@(0x29,0xC8))};if($type -ceq 'Integer'){Emit-JumpConditional -ConditionCode 0x80 -Label '__runtime_fail'}}
  'Multiply' {if($info.Size -eq 8){Emit-Bytes -Bytes ([byte[]]@(0x48,0x0F,0xAF,0xC2))}else{Emit-Bytes -Bytes ([byte[]]@(0x0F,0xAF,0xC1))};if($type -ceq 'Integer'){Emit-JumpConditional -ConditionCode 0x80 -Label '__runtime_fail'}}
  'Divide' {
   if($info.Size -eq 8){
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xD1,0x48,0x85,0xC9));Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
    if($info.Signed){
     $divideSafe=New-UniqueLabel -Prefix 'ir_div64_safe'
     Emit-Bytes -Bytes ([byte[]]@(0x48,0xBA));Emit-Bytes -Bytes ([BitConverter]::GetBytes([Int64]::MinValue))
     Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xD0));Emit-JumpConditional -ConditionCode 0x85 -Label $divideSafe
     Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xF9,0xFF));Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
     Mark-CodeLabel -Label $divideSafe
     Emit-Bytes -Bytes ([byte[]]@(0x48,0x99,0x48,0xF7,0xF9))
    }else{Emit-Bytes -Bytes ([byte[]]@(0x31,0xD2,0x48,0xF7,0xF1))}
   }else{
    Emit-Bytes -Bytes ([byte[]]@(0x85,0xC9));Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
    if($info.Signed){
     $divideSafe=New-UniqueLabel -Prefix 'ir_div32_safe'
     Emit-Bytes -Bytes ([byte[]]@(0x3D,0x00,0x00,0x00,0x80));Emit-JumpConditional -ConditionCode 0x85 -Label $divideSafe
     Emit-Bytes -Bytes ([byte[]]@(0x83,0xF9,0xFF));Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
     Mark-CodeLabel -Label $divideSafe
     Emit-Bytes -Bytes ([byte[]]@(0x99,0xF7,0xF9))
    }else{Emit-Bytes -Bytes ([byte[]]@(0x31,0xD2,0xF7,0xF1))}
   }
  }
 }
 if($info.Size -lt 8 -and -not [bool]$info.Boolean){Emit-NormalizePrimitiveEax -Type $type;Emit-ExtendPrimitiveToRax -Type $type}
 Emit-IRSaveResult -Instruction $Instruction
 $script:TempDepth=$base
}
function Emit-IRCompare {
 param([object]$Instruction)
 $ops=@($Instruction.Operands);if($ops.Count -ne 2){throw 'IR Compare requires two operands.'}
 $leftType=[string]$ops[0].Type;$info=Get-PrimitiveTypeInfo -Type $leftType
 if($null -eq $info){throw "IR Compare type '$leftType' is not a supported scalar primitive."}
 $base=[int]$script:TempDepth;$left=Get-TempSlotPosition -Depth $base
 $script:TempDepth=$base+1
 Emit-IRLoadValueRax -Value $ops[0];Emit-StoreRaxFrame -SlotPosition $left
 Emit-IRLoadValueRax -Value $ops[1]
 if($info.Size -eq 8){Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2));Emit-LoadRaxFrame -SlotPosition $left;Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xD0))}
 else{Emit-Bytes -Bytes ([byte[]]@(0x89,0xC1));Emit-LoadEaxFrame -SlotPosition $left;Emit-Bytes -Bytes ([byte[]]@(0x39,0xC8))}
 $unsigned=-not [bool]$info.Signed
 $cc=switch([string]$Instruction.Metadata.Operator){
  '<' {if($unsigned){0x92}else{0x9C}}
  '>' {if($unsigned){0x97}else{0x9F}}
  '<=' {if($unsigned){0x96}else{0x9E}}
  '>=' {if($unsigned){0x93}else{0x9D}}
  '==' {0x94}
  '!=' {0x95}
  default {throw "IR Compare has unsupported operator '$($Instruction.Metadata.Operator)'."}
 }
 Emit-Bytes -Bytes ([byte[]]@(0x0F,[byte]$cc,0xC0,0x0F,0xB6,0xC0))
 Emit-StoreRaxFrame -SlotPosition (Get-IRSlotPosition -Value $Instruction)
 $script:TempDepth=$base
}
function Emit-IRCast {
 param([object]$Instruction)
 $source=$Instruction.Operands[0];$srcInfo=Get-PrimitiveTypeInfo -Type ([string]$source.Type);$dstInfo=Get-PrimitiveTypeInfo -Type ([string]$Instruction.Type)
 if($null -eq $srcInfo -or $null -eq $dstInfo){throw 'IR cast selector requires primitive numeric source and target.'}
 Emit-IRLoadValueRax -Value $source
 if($srcInfo.Size -lt 8 -and -not [bool]$srcInfo.Boolean){Emit-NormalizePrimitiveEax -Type ([string]$source.Type);Emit-ExtendPrimitiveToRax -Type ([string]$source.Type)}
 if([string]$Instruction.Op -ceq 'CheckedCast' -and $srcInfo.Size -gt $dstInfo.Size){
  if($dstInfo.Signed){
   if($srcInfo.Signed){
    $bits=[int]$dstInfo.Size*8;$min=-([System.Numerics.BigInteger]::One -shl ($bits-1));$max=([System.Numerics.BigInteger]::One -shl ($bits-1))
    Emit-Bytes -Bytes ([byte[]]@(0x48,0xBA));Emit-Bytes -Bytes ([BitConverter]::GetBytes([Int64]$min));Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xD0));Emit-JumpConditional -ConditionCode 0x8C -Label '__runtime_fail'
    Emit-Bytes -Bytes ([byte[]]@(0x48,0xBA));Emit-Bytes -Bytes ([BitConverter]::GetBytes([Int64]$max));Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xD0));Emit-JumpConditional -ConditionCode 0x8D -Label '__runtime_fail'
   }else{
    $limit=[UInt64]([System.Numerics.BigInteger]::One -shl (([int]$dstInfo.Size*8)-1))
    Emit-Bytes -Bytes ([byte[]]@(0x48,0xBA));Emit-Bytes -Bytes ([BitConverter]::GetBytes($limit));Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xD0));Emit-JumpConditional -ConditionCode 0x83 -Label '__runtime_fail'
   }
  }elseif($srcInfo.Signed){
   Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0));Emit-JumpConditional -ConditionCode 0x88 -Label '__runtime_fail'
   $limit=[UInt64]([System.Numerics.BigInteger]::One -shl ([int]$dstInfo.Size*8))
   Emit-Bytes -Bytes ([byte[]]@(0x48,0xBA));Emit-Bytes -Bytes ([BitConverter]::GetBytes($limit));Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xD0));Emit-JumpConditional -ConditionCode 0x83 -Label '__runtime_fail'
  }
 }
 if($dstInfo.Size -ne 8){Emit-NormalizePrimitiveEax -Type ([string]$Instruction.Type);Emit-ExtendPrimitiveToRax -Type ([string]$Instruction.Type)}
 Emit-IRSaveResult -Instruction $Instruction
}
function Emit-IRBoundsCheck {
 param([object]$Instruction)
 $ops=@($Instruction.Operands);if($ops.Count -lt 2 -or $ops.Count -gt 3){throw 'IR BoundsCheck has invalid operand count.'}
 $base=[int]$script:TempDepth;$len=Get-TempSlotPosition -Depth $base;$a=Get-TempSlotPosition -Depth ($base+1);$z=Get-TempSlotPosition -Depth ($base+2)
 $script:TempDepth=$base+3
 Emit-IRLoadDescriptor -Value $ops[0];Emit-StoreEdxFrame -SlotPosition $len
 if($ops.Count -eq 2){
  Emit-IRLoadCheckedIndex32 -Value $ops[1]
  Emit-StoreEaxFrame -SlotPosition $a
  Emit-Bytes -Bytes ([byte[]]@(0x3B,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition $len)
  Emit-JumpConditional -ConditionCode 0x83 -Label '__runtime_fail'
 }else{
  Emit-IRLoadCheckedIndex32 -Value $ops[1];Emit-StoreEaxFrame -SlotPosition $a
  Emit-IRLoadCheckedIndex32 -Value $ops[2];Emit-StoreEaxFrame -SlotPosition $z
  Emit-LoadEaxFrame -SlotPosition $a;Emit-Bytes -Bytes ([byte[]]@(0x3B,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition $z);Emit-JumpConditional -ConditionCode 0x87 -Label '__runtime_fail'
  Emit-LoadEaxFrame -SlotPosition $z;Emit-Bytes -Bytes ([byte[]]@(0x3B,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition $len);Emit-JumpConditional -ConditionCode 0x87 -Label '__runtime_fail'
 }
 $script:TempDepth=$base
}
function Emit-IRLoadCheckedIndex32 {
 param([object]$Value)
 $info=Get-PrimitiveTypeInfo -Type ([string]$Value.Type)
 if($null -eq $info -or [bool]$info.Boolean){throw "IR index/length must be numeric, got $($Value.Type)."}
 Emit-IRLoadValueRax -Value $Value
 if([bool]$info.Signed){Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0));Emit-JumpConditional -ConditionCode 0x88 -Label '__runtime_fail'}
 if([int]$info.Size -eq 8){Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2,0x48,0xC1,0xEA,0x20,0x48,0x85,0xD2));Emit-JumpConditional -ConditionCode 0x85 -Label '__runtime_fail'}
}
function Emit-IRArrayAlloc {
 param([object]$Instruction)
 $operand=$Instruction.Operands[0];$base=[int]$script:TempDepth;$length=Get-TempSlotPosition -Depth $base;$size=Get-TempSlotPosition -Depth ($base+1)
 $script:TempDepth=$base+2
 Emit-IRLoadCheckedIndex32 -Value $operand
 Emit-Bytes -Bytes ([byte[]]@(0x3D));Emit-I32 -Value 0x00100000;Emit-JumpConditional -ConditionCode 0x87 -Label '__runtime_fail'
 Emit-StoreEaxFrame -SlotPosition $length
 $element=[string]$Instruction.Metadata.ElementType;$elSize=Get-IRTypeSize -Type $element
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xC0))
 if($elSize -gt 1){Emit-Bytes -Bytes ([byte[]]@(0x48,0x69,0xC0));Emit-I32 -Value $elSize;Emit-JumpConditional -ConditionCode 0x80 -Label '__runtime_fail'}
 $nz=New-UniqueLabel -Prefix 'ir_array_nonzero';Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0));Emit-JumpConditional -ConditionCode 0x85 -Label $nz;Emit-Bytes -Bytes ([byte[]]@(0x48,0xC7,0xC0,0x01,0x00,0x00,0x00));Mark-CodeLabel -Label $nz
 Emit-StoreRaxFrame -SlotPosition $size
 Emit-HeapBufferAllocation -ByteCountSlot $size
 $dest=Get-IRSlotPosition -Value $Instruction;Emit-StoreRaxFrame -SlotPosition $dest;Emit-LoadEdxFrame -SlotPosition $length;Emit-StoreEdxFrame -SlotPosition ($dest+8)
 $script:TempDepth=$base
}
function Emit-IRSliceMake {
 param([object]$Instruction)
 $ops=@($Instruction.Operands)
 $base=[int]$script:TempDepth
 $ptr=Get-TempSlotPosition -Depth $base
 $len=Get-TempSlotPosition -Depth ($base+1)
 $start=Get-TempSlotPosition -Depth ($base+2)
 $end=Get-TempSlotPosition -Depth ($base+3)
 $script:TempDepth=$base+4
 Emit-IRLoadDescriptor -Value $ops[0]
 Emit-StoreRaxFrame -SlotPosition $ptr
 Emit-StoreEdxFrame -SlotPosition $len
 Emit-IRLoadCheckedIndex32 -Value $ops[1]
 Emit-StoreEaxFrame -SlotPosition $start
 Emit-IRLoadCheckedIndex32 -Value $ops[2]
 Emit-StoreEaxFrame -SlotPosition $end
 $element=Get-SliceElementType -Type ([string]$Instruction.Type)
 Emit-LoadEaxFrame -SlotPosition $start
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xC0))
 $elementSize=Get-IRTypeSize -Type $element;if($elementSize -gt 1){Emit-Bytes -Bytes ([byte[]]@(0x48,0x69,0xC0));Emit-I32 -Value $elementSize}
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x03,0x85))
 Emit-I32 -Value (Get-FrameDisp -SlotPosition $ptr)
 $dest=Get-IRSlotPosition -Value $Instruction
 Emit-StoreRaxFrame -SlotPosition $dest
 Emit-LoadEaxFrame -SlotPosition $end
 Emit-Bytes -Bytes ([byte[]]@(0x2B,0x85))
 Emit-I32 -Value (Get-FrameDisp -SlotPosition $start)
 Emit-Bytes -Bytes ([byte[]]@(0x89,0xC2))
 Emit-StoreEdxFrame -SlotPosition ($dest+8)
 $script:TempDepth=$base
}
function Emit-IRWriteBuffer {
 param([int]$PointerSlot,[int]$LengthSlot)
 Emit-LoadRcxFrame -SlotPosition 0x78
 Emit-LoadRdxFrame -SlotPosition $PointerSlot
 Emit-LoadEaxFrame -SlotPosition $LengthSlot
 Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC0))
 Emit-LeaR9Frame -SlotPosition 0x70
 Emit-Win64CallIat -TargetRva ([UInt32]0x3078) -StackArguments @(@{Kind='Immediate';Value=0})
 Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0));Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
}
function Emit-IRPrintString {
 param([object]$Value)
 $slot=Get-IRSlotPosition -Value $Value
 Emit-IRWriteBuffer -PointerSlot $slot -LengthSlot ($slot+8)
 $newline=$script:IRDataByPool['runtime.print_newline']
 Emit-DataAddress -DataItem $newline
 $ptrTemp=Get-TempSlotPosition -Depth $script:TempDepth
 $script:TempDepth++
 Emit-StoreRaxFrame -SlotPosition $ptrTemp
 Emit-LoadRcxFrame -SlotPosition 0x78;Emit-LoadRdxFrame -SlotPosition $ptrTemp
 Emit-Bytes -Bytes ([byte[]]@(0x41,0xB8,0x02,0x00,0x00,0x00))
 Emit-LeaR9Frame -SlotPosition 0x70
 Emit-Win64CallIat -TargetRva ([UInt32]0x3078) -StackArguments @(@{Kind='Immediate';Value=0})
 Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0));Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
 $script:TempDepth--
}
function Emit-IRPrintInteger {
 param([object]$Value)
 $type=[string]$Value.Type;$info=Get-PrimitiveTypeInfo -Type $type;if($null -eq $info){throw "IR Print does not support scalar type '$type'."}
 Emit-IRLoadValueRax -Value $Value
 $signed64=($info.Size -eq 8 -and $info.Signed)
 if($signed64){
  $positive=New-UniqueLabel -Prefix 'ir_print_i64_positive';$ready=New-UniqueLabel -Prefix 'ir_print_i64_ready'
  Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0));Emit-JumpConditional -ConditionCode 0x89 -Label $positive
  Emit-Bytes -Bytes ([byte[]]@(0xC7,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition 0x68);Emit-I32 -Value 1;Emit-Bytes -Bytes ([byte[]]@(0x48,0xF7,0xD8));Emit-Jump -Label $ready
  Mark-CodeLabel -Label $positive;Emit-Bytes -Bytes ([byte[]]@(0xC7,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition 0x68);Emit-I32 -Value 0;Mark-CodeLabel -Label $ready
  Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC0));$format=Register-DataConstant -Value '%I64u'
  Emit-LeaRcxFrame -SlotPosition 0x30;Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC1,0x01));Emit-DataAddress -DataItem $format;Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2));Emit-CallIat -TargetRva ([UInt32]0x3090)
  Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0));Emit-JumpConditional -ConditionCode 0x8E -Label '__runtime_fail';Emit-StoreEaxFrame -SlotPosition 0x74
  $noSign=New-UniqueLabel -Prefix 'ir_print_i64_nosign';$done=New-UniqueLabel -Prefix 'ir_print_i64_done'
  Emit-LoadEaxFrame -SlotPosition 0x68;Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0));Emit-JumpConditional -ConditionCode 0x84 -Label $noSign
  Emit-LeaRaxFrame -SlotPosition 0x30;Emit-Bytes -Bytes ([byte[]]@(0xC6,0x00,0x2D));Emit-StoreRaxFrame -SlotPosition 0x60
  Emit-LoadEaxFrame -SlotPosition 0x74;Emit-Bytes -Bytes ([byte[]]@(0xFF,0xC0));Emit-StoreEaxFrame -SlotPosition 0x74;Emit-Jump -Label $done
  Mark-CodeLabel -Label $noSign;Emit-LeaRaxFrame -SlotPosition 0x30;Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC0,0x01));Emit-StoreRaxFrame -SlotPosition 0x60
  Mark-CodeLabel -Label $done
 }else{
  if($info.Size -eq 8){$formatText='%I64u';Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC0))}
  else{$formatText=if($info.Boolean -or $info.Signed){'%d'}else{'%u'};Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC0))}
  $format=Register-DataConstant -Value $formatText
  Emit-LeaRcxFrame -SlotPosition 0x30;Emit-DataAddress -DataItem $format;Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2));Emit-CallIat -TargetRva ([UInt32]0x3090)
  Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0));Emit-JumpConditional -ConditionCode 0x8E -Label '__runtime_fail';Emit-StoreEaxFrame -SlotPosition 0x74
  Emit-LeaRaxFrame -SlotPosition 0x30;Emit-StoreRaxFrame -SlotPosition 0x60
 }
 Emit-LoadRaxFrame -SlotPosition 0x60;Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2));Emit-LoadEaxFrame -SlotPosition 0x74
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xC0,0x48,0x01,0xC2,0xC6,0x02,0x0D,0xC6,0x42,0x01,0x0A))
 Emit-LoadRcxFrame -SlotPosition 0x78;Emit-LoadRdxFrame -SlotPosition 0x60;Emit-LoadEaxFrame -SlotPosition 0x74
 Emit-Bytes -Bytes ([byte[]]@(0x83,0xC0,0x02,0x41,0x89,0xC0));Emit-LeaR9Frame -SlotPosition 0x70
 Emit-Win64CallIat -TargetRva ([UInt32]0x3078) -StackArguments @(@{Kind='Immediate';Value=0})
 Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0));Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
}
function Emit-IRBuiltinArguments {
 param([object[]]$Values,[int]$BaseDepth)
 for($i=0;$i -lt $Values.Count;$i++){
  $value=$Values[$i];$slot=Get-TempSlotPosition -Depth ($BaseDepth+$i)
  if(Test-IRFatValueType -Type ([string]$value.Type)){Emit-IRLoadDescriptor -Value $value;Emit-StoreRaxFrame -SlotPosition $slot;Emit-StoreEdxFrame -SlotPosition ($slot+8)}
  else{Emit-IRLoadValueRax -Value $value;Emit-StoreRaxFrame -SlotPosition $slot}
  $script:TempDepth=$BaseDepth+$i+1
 }
}
function Emit-IRBuiltinCall {
    param([object]$Instruction)
    $Node=[pscustomobject]@{Builtin=[string]$Instruction.Metadata.Builtin;Arguments=@($Instruction.Operands);Line=0;Column=0}
    $baseDepth = [int]$script:TempDepth
    $argSlots = [System.Collections.Generic.List[int]]::new()
    switch ($Node.Builtin) {
        'AbiNonvolatileProbe' {
            Emit-NonvolatileRegisterProbe -Node $Node -BaseDepth $baseDepth
            $script:TempDepth = $baseDepth
            Emit-IRSaveResult -Instruction $Instruction
            return
        }
        'StringLength' {
            Emit-IRLoadDescriptor -Value $Instruction.Operands[0]
            Emit-Bytes -Bytes ([byte[]]@(0x89, 0xD0))
            Emit-IRSaveResult -Instruction $Instruction
            return
        }
        'CommandLine' {
            $pointerSlot=Get-TempSlotPosition -Depth $baseDepth
            $script:TempDepth=$baseDepth+1
            Emit-Win64CallIat -TargetRva ([UInt32]0x3190) # GetCommandLineA
            Emit-StoreRaxFrame -SlotPosition $pointerSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC1)) # RCX = command line
            Emit-Win64CallIat -TargetRva ([UInt32]0x31A0) # lstrlenA
            Emit-Bytes -Bytes ([byte[]]@(0x89,0xC2)) # EDX = byte length
            Emit-LoadRaxFrame -SlotPosition $pointerSlot
            $script:TempDepth=$baseDepth
            Emit-IRSaveResult -Instruction $Instruction
            return
        }
        'Log' {
            Emit-IRPrintString -Value $Instruction.Operands[0]
            Emit-Bytes -Bytes ([byte[]]@(0xB8, 0x01, 0x00, 0x00, 0x00))
            Emit-IRSaveResult -Instruction $Instruction
            return
        }
        'StringEqual' {
            Emit-IRBuiltinArguments -Values @($Instruction.Operands) -BaseDepth $baseDepth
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
            Emit-IRSaveResult -Instruction $Instruction
            return
        }
    }
    Emit-IRBuiltinArguments -Values @($Instruction.Operands) -BaseDepth $baseDepth
    for ($i = 0; $i -lt $Instruction.Operands.Count; $i++) { $argSlots.Add((Get-TempSlotPosition -Depth ($baseDepth + $i))) }
    switch ($Node.Builtin) {
        'ReadFile' {
            $pathSlot=$argSlots[0]
            $handleSlot=Get-TempSlotPosition -Depth ($baseDepth+1)
            $lengthSlot=Get-TempSlotPosition -Depth ($baseDepth+2)
            $sizeSlot=Get-TempSlotPosition -Depth ($baseDepth+3)
            $bufferSlot=Get-TempSlotPosition -Depth ($baseDepth+4)
            $fileSizeScratch=$script:ActiveContext.ScratchPosition
            $readCountScratch=$script:ActiveContext.ScratchPosition+0x1000
            $script:TempDepth=$baseDepth+5
            Emit-CreateFileForPath -PathSlot $pathSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xF8,0xFF)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
            Emit-StoreRaxFrame -SlotPosition $handleSlot
            Emit-LoadRcxFrame -SlotPosition $handleSlot
            Emit-LeaRdxFrame -SlotPosition $fileSizeScratch
            Emit-Win64CallIat -TargetRva ([UInt32]0x30A8) # GetFileSizeEx
            Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x83,0xBD)); Emit-I32 -Value (Get-FrameDisp -SlotPosition ($fileSizeScratch+4))
            Emit-Bytes -Bytes ([byte[]]@(0x00)); Emit-JumpConditional -ConditionCode 0x85 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x81,0xBD)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $fileSizeScratch)
            Emit-I32 -Value 0x00100000; Emit-JumpConditional -ConditionCode 0x87 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x8B,0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $fileSizeScratch)
            Emit-StoreEaxFrame -SlotPosition $lengthSlot
            Emit-Bytes -Bytes ([byte[]]@(0x83,0xC0,0x01,0x89,0xC0))
            Emit-StoreRaxFrame -SlotPosition $sizeSlot
            Emit-HeapBufferAllocation -ByteCountSlot $sizeSlot
            Emit-StoreRaxFrame -SlotPosition $bufferSlot
            Emit-LoadRcxFrame -SlotPosition $handleSlot
            Emit-LoadRdxFrame -SlotPosition $bufferSlot
            Emit-LoadEaxFrame -SlotPosition $lengthSlot
            Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC0))
            Emit-LeaR9Frame -SlotPosition $readCountScratch
            Emit-Win64CallIat -TargetRva ([UInt32]0x30B0) -StackArguments @(@{Kind='Immediate';Value=0}) # ReadFile
            Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x8B,0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $readCountScratch)
            Emit-StoreEaxFrame -SlotPosition $lengthSlot
            Emit-LoadRaxFrame -SlotPosition $bufferSlot
            Emit-LoadEdxFrame -SlotPosition $lengthSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xD2,0x48,0x01,0xD0,0xC6,0x00,0x00))
            Emit-LoadRcxFrame -SlotPosition $handleSlot
            Emit-Win64CallIat -TargetRva ([UInt32]0x30B8) # CloseHandle
            Emit-LoadRaxFrame -SlotPosition $bufferSlot
            Emit-LoadEdxFrame -SlotPosition $lengthSlot
            $script:TempDepth=$baseDepth
            Emit-IRSaveResult -Instruction $Instruction
            return
        }
        'WriteFile' {
            $pathSlot=$argSlots[0]; $contentSlot=$argSlots[1]
            $handleSlot=Get-TempSlotPosition -Depth ($baseDepth+2)
            $writtenScratch=$script:ActiveContext.ScratchPosition+0x1000
            $script:TempDepth=$baseDepth+3
            Emit-LoadRaxFrame -SlotPosition $pathSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC1,0xBA,0x00,0x00,0x00,0x40,0x45,0x33,0xC0,0x45,0x33,0xC9))
            Emit-Win64CallIat -TargetRva ([UInt32]0x30A0) -StackArguments @(
                @{Kind='Immediate';Value=2},
                @{Kind='Immediate';Value=0x80},
                @{Kind='Immediate';Value=0}
            ) # CreateFileA, CREATE_ALWAYS
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xF8,0xFF)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
            Emit-StoreRaxFrame -SlotPosition $handleSlot
            Emit-LoadRcxFrame -SlotPosition $handleSlot
            Emit-LoadRdxFrame -SlotPosition $contentSlot
            Emit-LoadEaxFrame -SlotPosition ($contentSlot+8)
            Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC0))
            Emit-LeaR9Frame -SlotPosition $writtenScratch
            Emit-Win64CallIat -TargetRva ([UInt32]0x3078) -StackArguments @(@{Kind='Immediate';Value=0}) # WriteFile
            Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
            Emit-LoadRcxFrame -SlotPosition $handleSlot
            Emit-Win64CallIat -TargetRva ([UInt32]0x30B8) # CloseHandle
            Emit-Bytes -Bytes ([byte[]]@(0x8B,0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $writtenScratch)
            $script:TempDepth=$baseDepth
            Emit-IRSaveResult -Instruction $Instruction
            return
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
            Emit-Win64CallIat -TargetRva ([UInt32]0x30B0) -StackArguments @(
                @{ Kind = 'Immediate'; Value = 0 }
            ) # ReadFile; Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failRead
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
            Emit-Win64CallIat -TargetRva ([UInt32]0x30B0) -StackArguments @(
                @{ Kind = 'Immediate'; Value = 0 }
            ) # ReadFile; Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failRead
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
            Emit-Win64CallIat -TargetRva ([UInt32]0x30F0) -StackArguments @(
                @{ Kind = 'Immediate'; Value = -2147483648 },
                @{ Kind = 'Immediate'; Value = -2147483648 },
                @{ Kind = 'Immediate'; Value = 320 },
                @{ Kind = 'Immediate'; Value = 240 },
                @{ Kind = 'Immediate'; Value = 0 },
                @{ Kind = 'Immediate'; Value = 0 },
                @{ Kind = 'FrameQword'; SlotPosition = $instanceSlot },
                @{ Kind = 'Immediate'; Value = 0 }
            ) # CreateWindowExA; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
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
        default { throw "Unsupported verified IR runtime builtin '$($Instruction.Metadata.Builtin)' ." }
    }
    $script:TempDepth = $baseDepth
    Emit-IRSaveResult -Instruction $Instruction
}
function Emit-IRCall {
 param([object]$Instruction,[bool]$Sret=$false)
 $callee=[string]$Instruction.Metadata.Callee
 if([bool]$Instruction.Metadata.Intrinsic){throw "IR intrinsic call '$callee' is not in the current native IR selector contract."}
 if(-not $script:Functions.ContainsKey($callee)){throw "IR call target '$callee' is not in the self-contained module."}
 $base=[int]$script:TempDepth;$argBase=Get-TempSlotPosition -Depth $base
 $argCount=@($Instruction.Operands).Count;$shift=if($Sret){1}else{0};$total=$argCount+$shift
 if($total -gt 16){throw "IR call '$callee' exceeds 16 Win64 integer argument slots."}
 $script:TempDepth=$base+$total
 if($Sret){Emit-LeaRaxFrame -SlotPosition (Get-IRSlotPosition -Value $Instruction);Emit-StoreRaxFrame -SlotPosition $argBase}
 for($i=0;$i -lt $argCount;$i++){
  $arg=$Instruction.Operands[$i];$slot=Get-TempSlotPosition -Depth ($base+$shift+$i)
  if((Test-StructType -Type ([string]$arg.Type)) -or (Test-IRFatValueType -Type ([string]$arg.Type))){Emit-LeaRaxFrame -SlotPosition (Get-IRSlotPosition -Value $arg)}
  else{Emit-IRLoadValueRax -Value $arg}
  Emit-StoreRaxFrame -SlotPosition $slot
 }
 $stackCount=[Math]::Max(0,$total-4);$callFrame=Align-Up -Value (0x20+($stackCount*8)) -Alignment 0x10
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x81,0xEC));Emit-I32 -Value $callFrame
 for($i=0;$i -lt $total;$i++){
  Emit-LoadRaxFrame -SlotPosition (Get-TempSlotPosition -Depth ($base+$i))
  if($i -lt 4){
   switch($i){0{Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC1))}1{Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2))}2{Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC0))}3{Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC1))}}
  }else{Emit-StackArgumentRax -Offset (0x20+(($i-4)*8))}
 }
 Emit-CallFunction -Name $callee
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x81,0xC4));Emit-I32 -Value $callFrame
 $script:TempDepth=$base
 if(-not $Sret){Emit-IRSaveResult -Instruction $Instruction}
}
function Emit-IRPhiCopies {
 param([string]$SourceLabel,[string]$TargetLabel)
 if(-not $script:IRCurrentBlockMap.ContainsKey($TargetLabel)){throw "IR phi target '$TargetLabel' is not a block."}
 $target=$script:IRCurrentBlockMap[$TargetLabel]
 foreach($phi in @($target.Instructions|Where-Object{$_.Op -ceq 'Phi'})){
  $incoming=@($phi.Metadata.IncomingBlocks);$values=@($phi.Operands);$match=-1
  for($i=0;$i -lt $incoming.Count;$i++){if([string]$incoming[$i] -ceq $SourceLabel){$match=$i;break}}
  if($match -lt 0 -or $match -ge $values.Count){throw "IR Phi $($phi.Result) has no input for edge $SourceLabel -> $TargetLabel."}
  $source=$values[$match];$destSlot=Get-IRSlotPosition -Value $phi;$sourceSlot=Get-IRSlotPosition -Value $source
  if(Test-StructType -Type ([string]$phi.Type)){
   $base=[int]$script:TempDepth;$dst=Get-TempSlotPosition -Depth $base;$src=Get-TempSlotPosition -Depth ($base+1);$script:TempDepth=$base+2
   Emit-LeaRaxFrame -SlotPosition $destSlot;Emit-StoreRaxFrame -SlotPosition $dst
   Emit-LeaRaxFrame -SlotPosition $sourceSlot;Emit-StoreRaxFrame -SlotPosition $src
   Emit-IRCopyMemory -DestinationTemp $dst -SourceTemp $src -Size (Get-IRTypeSize -Type ([string]$phi.Type))
   $script:TempDepth=$base
  }elseif(Test-IRFatValueType -Type ([string]$phi.Type)){
   Emit-LoadRaxFrame -SlotPosition $sourceSlot;Emit-StoreRaxFrame -SlotPosition $destSlot
   Emit-LoadEdxFrame -SlotPosition ($sourceSlot+8);Emit-StoreEdxFrame -SlotPosition ($destSlot+8)
  }else{
   Emit-LoadRaxFrame -SlotPosition $sourceSlot;Emit-StoreRaxFrame -SlotPosition $destSlot
  }
 }
}
function Emit-IRReturn {
 param([object]$Terminator,[bool]$Entry)
 if($Entry){
  Emit-Bytes -Bytes ([byte[]]@(0x31,0xC9,0x48,0x83,0xEC,0x20));Emit-CallIat -TargetRva ([UInt32]0x3080);Emit-Bytes -Bytes ([byte[]]@(0xCC));return
 }
 $type=[string]$script:IRCurrentFunction.ReturnType;$value=$Terminator.Operand
 if($type -cne 'Void'){
  if($null -eq $value){throw "IR function $($script:IRCurrentFunction.Name) returns $type without a value."}
  if(Test-StructType -Type $type){
   $base=[int]$script:TempDepth;$dst=Get-TempSlotPosition -Depth $base;$src=Get-TempSlotPosition -Depth ($base+1);$script:TempDepth=$base+2
   Emit-LoadRaxFrame -SlotPosition 0x80;Emit-StoreRaxFrame -SlotPosition $dst
   Emit-LeaRaxFrame -SlotPosition (Get-IRSlotPosition -Value $value);Emit-StoreRaxFrame -SlotPosition $src
   Emit-IRCopyMemory -DestinationTemp $dst -SourceTemp $src -Size (Get-IRTypeSize -Type $type)
   $script:TempDepth=$base
  }elseif(Test-SliceType -Type $type){
   $src=Get-IRSlotPosition -Value $value
   Emit-LoadRaxFrame -SlotPosition 0x80
   Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC2))
   Emit-LoadRaxFrame -SlotPosition $src;Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0x02))
   Emit-LoadEaxFrame -SlotPosition ($src+8);Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0x42,0x08))
  }elseif(Test-IRFatValueType -Type $type){
   $src=Get-IRSlotPosition -Value $value;Emit-LoadRaxFrame -SlotPosition $src;Emit-LoadEdxFrame -SlotPosition ($src+8)
  }else{Emit-IRLoadValueRax -Value $value}
 }
 Emit-Epilogue
}
function Emit-IRStringConcat {
 param([object]$Instruction)
 $ops=@($Instruction.Operands);if($ops.Count -ne 2){throw 'IR StringConcat requires two operands.'}
 $base=[int]$script:TempDepth
 $leftPtr=Get-TempSlotPosition -Depth $base;$leftLen=Get-TempSlotPosition -Depth ($base+1)
 $rightPtr=Get-TempSlotPosition -Depth ($base+2);$rightLen=Get-TempSlotPosition -Depth ($base+3)
 $totalLen=Get-TempSlotPosition -Depth ($base+4);$allocSize=Get-TempSlotPosition -Depth ($base+5)
 $script:TempDepth=$base+6
 Emit-IRLoadDescriptor -Value $ops[0];Emit-StoreRaxFrame -SlotPosition $leftPtr;Emit-StoreEdxFrame -SlotPosition $leftLen
 Emit-IRLoadDescriptor -Value $ops[1];Emit-StoreRaxFrame -SlotPosition $rightPtr;Emit-StoreEdxFrame -SlotPosition $rightLen
 Emit-LoadEaxFrame -SlotPosition $leftLen
 Emit-Bytes -Bytes ([byte[]]@(0x03,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition $rightLen)
 Emit-JumpConditional -ConditionCode 0x82 -Label '__runtime_fail'
 Emit-StoreEaxFrame -SlotPosition $totalLen
 Emit-Bytes -Bytes ([byte[]]@(0x3D));Emit-I32 -Value 0x00100000;Emit-JumpConditional -ConditionCode 0x87 -Label '__runtime_fail'
 Emit-Bytes -Bytes ([byte[]]@(0x83,0xC0,0x01));Emit-JumpConditional -ConditionCode 0x82 -Label '__runtime_fail'
 Emit-StoreRaxFrame -SlotPosition $allocSize
 Emit-HeapBufferAllocation -ByteCountSlot $allocSize
 $dest=Get-TempSlotPosition -Depth ($base+6);Emit-StoreRaxFrame -SlotPosition $dest
 Emit-LoadRcxFrame -SlotPosition $dest;Emit-LoadRdxFrame -SlotPosition $leftPtr
 Emit-LoadEaxFrame -SlotPosition $leftLen;Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC0));Emit-Win64CallIat -TargetRva ([UInt32]0x3198)
 Emit-LoadRaxFrame -SlotPosition $dest;Emit-LoadEdxFrame -SlotPosition $leftLen
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xD2,0x48,0x01,0xC2,0x48,0x89,0xD1))
 Emit-LoadRdxFrame -SlotPosition $rightPtr;Emit-LoadEaxFrame -SlotPosition $rightLen
 Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC0));Emit-Win64CallIat -TargetRva ([UInt32]0x3198)
 Emit-LoadRaxFrame -SlotPosition $dest;Emit-LoadEdxFrame -SlotPosition $totalLen
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xD2,0x48,0x01,0xD0,0xC6,0x00,0x00))
 Emit-LoadRaxFrame -SlotPosition $dest;Emit-LoadEdxFrame -SlotPosition $totalLen
 Emit-IRSaveResult -Instruction $Instruction
 $script:TempDepth=$base
}
function Emit-IRStringRangeCheck {
 param([object]$Instruction)
 $ops=@($Instruction.Operands);if($ops.Count -ne 3){throw 'IR StringRangeCheck requires string, start and length.'}
 $base=[int]$script:TempDepth;$len=Get-TempSlotPosition -Depth $base;$start=Get-TempSlotPosition -Depth ($base+1);$count=Get-TempSlotPosition -Depth ($base+2)
 $script:TempDepth=$base+3
 Emit-IRLoadDescriptor -Value $ops[0];Emit-StoreEdxFrame -SlotPosition $len
 Emit-IRLoadCheckedIndex32 -Value $ops[1];Emit-StoreEaxFrame -SlotPosition $start
 Emit-IRLoadCheckedIndex32 -Value $ops[2];Emit-StoreEaxFrame -SlotPosition $count
 Emit-LoadEaxFrame -SlotPosition $start
 Emit-Bytes -Bytes ([byte[]]@(0x03,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition $count)
 Emit-JumpConditional -ConditionCode 0x82 -Label '__runtime_fail'
 Emit-Bytes -Bytes ([byte[]]@(0x3B,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition $len)
 Emit-JumpConditional -ConditionCode 0x87 -Label '__runtime_fail'
 $script:TempDepth=$base
}
function Emit-IRSubstring {
 param([object]$Instruction)
 $ops=@($Instruction.Operands);if($ops.Count -ne 3){throw 'IR Substring requires string, start and length.'}
 $base=[int]$script:TempDepth
 $srcPtr=Get-TempSlotPosition -Depth $base;$srcLen=Get-TempSlotPosition -Depth ($base+1)
 $start=Get-TempSlotPosition -Depth ($base+2);$count=Get-TempSlotPosition -Depth ($base+3)
 $size=Get-TempSlotPosition -Depth ($base+4);$dest=Get-TempSlotPosition -Depth ($base+5)
 $script:TempDepth=$base+6
 Emit-IRLoadDescriptor -Value $ops[0];Emit-StoreRaxFrame -SlotPosition $srcPtr;Emit-StoreEdxFrame -SlotPosition $srcLen
 Emit-IRLoadCheckedIndex32 -Value $ops[1];Emit-StoreEaxFrame -SlotPosition $start
 Emit-IRLoadCheckedIndex32 -Value $ops[2];Emit-StoreEaxFrame -SlotPosition $count
 Emit-LoadEaxFrame -SlotPosition $count
 Emit-Bytes -Bytes ([byte[]]@(0x83,0xC0,0x01));Emit-JumpConditional -ConditionCode 0x82 -Label '__runtime_fail'
 Emit-StoreRaxFrame -SlotPosition $size
 Emit-HeapBufferAllocation -ByteCountSlot $size
 Emit-StoreRaxFrame -SlotPosition $dest
 Emit-LoadRaxFrame -SlotPosition $srcPtr;Emit-LoadEdxFrame -SlotPosition $start
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xD2,0x48,0x01,0xC2,0x48,0x89,0xD2))
 Emit-LoadRcxFrame -SlotPosition $dest;Emit-LoadEaxFrame -SlotPosition $count
 Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC0));Emit-Win64CallIat -TargetRva ([UInt32]0x3198)
 Emit-LoadRaxFrame -SlotPosition $dest;Emit-LoadEdxFrame -SlotPosition $count
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xD2,0x48,0x01,0xD0,0xC6,0x00,0x00))
 Emit-LoadRaxFrame -SlotPosition $dest;Emit-LoadEdxFrame -SlotPosition $count
 Emit-IRSaveResult -Instruction $Instruction
 $script:TempDepth=$base
}
function Emit-IRStringIndex {
 param([object]$Instruction)
 $ops=@($Instruction.Operands);if($ops.Count -ne 2){throw 'IR StringIndex requires string and index.'}
 $base=[int]$script:TempDepth
 $ptr=Get-TempSlotPosition -Depth $base;$length=Get-TempSlotPosition -Depth ($base+1);$index=Get-TempSlotPosition -Depth ($base+2)
 $script:TempDepth=$base+3
 Emit-IRLoadDescriptor -Value $ops[0];Emit-StoreRaxFrame -SlotPosition $ptr;Emit-StoreEdxFrame -SlotPosition $length
 Emit-IRLoadCheckedIndex32 -Value $ops[1];Emit-StoreEaxFrame -SlotPosition $index
 Emit-LoadEaxFrame -SlotPosition $index
 Emit-Bytes -Bytes ([byte[]]@(0x3B,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition $length)
 Emit-JumpConditional -ConditionCode 0x83 -Label '__runtime_fail'
 Emit-LoadEaxFrame -SlotPosition $index;Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xC0))
 Emit-LoadRdxFrame -SlotPosition $ptr;Emit-Bytes -Bytes ([byte[]]@(0x48,0x01,0xD0,0x0F,0xB6,0x00))
 Emit-IRSaveResult -Instruction $Instruction
 $script:TempDepth=$base
}
function Emit-IRInstruction {
 param([object]$Instruction)
 switch([string]$Instruction.Op){
  'Const' {Emit-IRConst -Instruction $Instruction}
  'Param' {Emit-IRParam -Instruction $Instruction}
  'Alloca' {}
  'Load' {
   $base=[int]$script:TempDepth;$addr=Get-TempSlotPosition -Depth $base;$script:TempDepth=$base+1
   Emit-IRAddressRax -Value $Instruction.Operands[0];Emit-StoreRaxFrame -SlotPosition $addr
   Emit-IRLoadFromAddress -Instruction $Instruction -AddressTemp $addr
   $script:TempDepth=$base
  }
  'Store' {Emit-IRStoreInstruction -Instruction $Instruction}
  {$_ -in @('Add','Subtract','Multiply','Divide')} {Emit-IRBinary -Instruction $Instruction}
  'Compare' {Emit-IRCompare -Instruction $Instruction}
  'CheckedCast' {Emit-IRCast -Instruction $Instruction}
  'TruncCast' {Emit-IRCast -Instruction $Instruction}
  'ToBoolean' {Emit-IRLoadValueRax -Value $Instruction.Operands[0];Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0,0x0F,0x95,0xC0,0x0F,0xB6,0xC0));Emit-IRSaveResult -Instruction $Instruction}
  'Not' {Emit-IRLoadValueRax -Value $Instruction.Operands[0];Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0,0x0F,0x94,0xC0,0x0F,0xB6,0xC0));Emit-IRSaveResult -Instruction $Instruction}
  'Negate' {Emit-IRLoadValueRax -Value $Instruction.Operands[0];if((Get-IRTypeSize -Type ([string]$Instruction.Type)) -eq 8){Emit-Bytes -Bytes ([byte[]]@(0x48,0xF7,0xD8))}else{Emit-Bytes -Bytes ([byte[]]@(0xF7,0xD8))};Emit-IRSaveResult -Instruction $Instruction}
  'FieldAddr' {Emit-IRAddressInstruction -Instruction $Instruction}
  'IndexAddr' {Emit-IRAddressInstruction -Instruction $Instruction}
  'NullCheck' {Emit-IRLoadValueRax -Value $Instruction.Operands[0];Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0));Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'}
  'BoundsCheck' {Emit-IRBoundsCheck -Instruction $Instruction}
  'ArrayAlloc' {Emit-IRArrayAlloc -Instruction $Instruction}
  'SliceMake' {Emit-IRSliceMake -Instruction $Instruction}
  'Len' {Emit-IRLoadDescriptor -Value $Instruction.Operands[0];Emit-Bytes -Bytes ([byte[]]@(0x89,0xD0));Emit-IRSaveResult -Instruction $Instruction}
  'AggregateInit' {Emit-IRAggregateInit -Instruction $Instruction}
  'StringConcat' {Emit-IRStringConcat -Instruction $Instruction}
  'StringRangeCheck' {Emit-IRStringRangeCheck -Instruction $Instruction}
  'Substring' {Emit-IRSubstring -Instruction $Instruction}
  'StringIndex' {Emit-IRStringIndex -Instruction $Instruction}
  'RuntimeBuiltin' {Emit-IRBuiltinCall -Instruction $Instruction}
  'CallDirect' {Emit-IRCall -Instruction $Instruction}
  'CallSRet' {Emit-IRCall -Instruction $Instruction -Sret $true}
  'Print' {if([string]$Instruction.Metadata.ValueType -ceq 'String'){Emit-IRPrintString -Value $Instruction.Operands[0]}else{Emit-IRPrintInteger -Value $Instruction.Operands[0]}}
  'Phi' {}
  default {throw "AST-free IR selector does not support opcode '$($Instruction.Op)'."}
 }
}
function Emit-IRFunctionFromInstructions {
 param([object]$Function,[string]$Prefix,[bool]$Entry=$false)
 $script:IRCurrentFunction=$Function
 $script:IRTempSpillCount=@($Function.RegisterSlots|Where-Object{$_.StorageClass -ceq 'Spill'}).Count
 $script:IRCurrentDefinitions=@{};$script:IRCurrentRegisterSlots=@{};$script:IRCurrentLocalSlots=@{};$script:IRCurrentBlockMap=@{}
 foreach($slot in @($Function.RegisterSlots)){$script:IRCurrentRegisterSlots[[string]$slot.Id]=$slot}
 foreach($local in @($Function.LocalSlots)){$script:IRCurrentLocalSlots[[string]$local.Slot]=$local}
 foreach($block in @($Function.BasicBlocks)){
  $script:IRCurrentBlockMap[[string]$block.Label]=$block
  foreach($instruction in @($block.Instructions)){if($null -ne $instruction.Result){$script:IRCurrentDefinitions[[string]$instruction.Result]=$instruction}}
 }
 $labels=@{}
 foreach($block in @($Function.BasicBlocks)){
  if([string]$block.Label -ceq 'entry'){$labels[$block.Label]=if($Entry){'__entry'}else{$script:Functions[$Function.Name].Label}}
  else{$labels[$block.Label]=('{0}_{1}' -f $Prefix,$block.Label)}
 }
 foreach($block in @($Function.BasicBlocks)){
  if([string]$block.Label -cne 'entry'){Mark-CodeLabel -Label $labels[$block.Label]}
  $script:TempDepth=0
  foreach($instruction in @($block.Instructions)){Emit-IRInstruction -Instruction $instruction}
  $term=$block.Terminator
  switch([string]$term.Op){
   'Br' {Emit-IRPhiCopies -SourceLabel ([string]$block.Label) -TargetLabel ([string]$term.Target);Emit-Jump -Label $labels[[string]$term.Target]}
   'CondBr' {
    $falseMove=New-UniqueLabel -Prefix 'ir_cond_false'
    Emit-IRLoadValueRax -Value $term.Condition
    Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $falseMove
    Emit-IRPhiCopies -SourceLabel ([string]$block.Label) -TargetLabel ([string]$term.TrueTarget)
    Emit-Jump -Label $labels[[string]$term.TrueTarget]
    Mark-CodeLabel -Label $falseMove
    Emit-IRPhiCopies -SourceLabel ([string]$block.Label) -TargetLabel ([string]$term.FalseTarget)
    Emit-Jump -Label $labels[[string]$term.FalseTarget]
   }
   'Ret' {Emit-IRReturn -Terminator $term -Entry $Entry}
   default {throw "AST-free IR selector received unknown terminator '$($term.Op)'."}
  }
 }
}
function New-IRNativeContext {
 param([object]$Function)
 $slotEnd=0
 foreach($local in @($Function.LocalSlots)){$slotEnd=[Math]::Max($slotEnd,([int]$local.Slot+[int]$local.Units))}
 $frame=[int]$Function.FrameSize;$scratch=[int]($frame-0x1010)
 $temps=[int](($scratch-0x80-($slotEnd*16))/16)
 if($temps -lt 1 -or (($scratch-0x80-($slotEnd*16))%16) -ne 0){throw "IR function $($Function.Name) has an impossible scratch/frame layout."}
 return [pscustomobject]@{Name=[string]$Function.Name;FrameSize=$frame;SlotCount=$slotEnd;TempSlots=$temps;ScratchPosition=$scratch}
}
function Emit-IRModuleFromInstructions {
 param([object]$Module)
 $entry=@($Module.Functions|Where-Object{[bool]$_.IsEntry}|Select-Object -First 1)
 if($entry.Count -ne 1){throw 'AST-free IR module needs exactly one entry FunctionIR.'}
 $script:MainContext=New-IRNativeContext -Function $entry[0]
 $script:Functions=[System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
 foreach($function in @($Module.Functions|Where-Object{-not [bool]$_.IsEntry}|Sort-Object Index)){
  $label=('__ir_fn_{0}_{1}' -f $function.Index,$function.Name)
  $context=New-IRNativeContext -Function $function
  $script:Functions.Add([string]$function.Name,[pscustomobject]@{Name=$function.Name;Label=$label;Index=$function.Index;Context=$context;Parameters=$function.Parameters;ReturnType=$function.ReturnType})
 }
 $script:Modules=[System.Collections.Generic.List[object]]::new();$script:Modules.Add([pscustomobject]@{Path=$CompileIRJsonPath})
 $script:DataItems=[System.Collections.Generic.List[object]]::new();$script:DataMap=[System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
 $script:IRDataByPool=[System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
 $script:IRRuntimeImportByName=[System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
 foreach($runtimeImport in @($Module.RuntimeImports)){$script:IRRuntimeImportByName.Add([string]$runtimeImport.Name,$runtimeImport)}
 $script:DataLength=8
 foreach($entryData in @($Module.ReadOnlyData)){
  $bytes=[byte[]]@($entryData.Bytes|ForEach-Object{[byte]$_})
  $item=[pscustomobject]@{Value=[string]$entryData.Value;PoolId=[string]$entryData.PoolId;Offset=[int]$script:DataLength;Bytes=$bytes}
  $script:IRDataByPool.Add([string]$item.PoolId,$item)
  $script:DataItems.Add($item)
  if(-not $script:DataMap.ContainsKey([string]$item.Value)){$script:DataMap.Add([string]$item.Value,$item)}
  $script:DataLength += $bytes.Length
 }
 $script:ActiveContext=$script:MainContext
 Mark-CodeLabel -Label '__entry'
 Emit-Prologue -Context $script:MainContext
 Emit-IRFunctionFromInstructions -Function $entry[0] -Prefix '__ir_entry' -Entry $true
 Mark-CodeLabel -Label '__runtime_fail'
 Emit-Bytes -Bytes ([byte[]]@(0xB9,0x01,0x00,0x00,0x00,0x48,0x83,0xEC,0x20));Emit-CallIat -TargetRva ([UInt32]0x3080);Emit-Bytes -Bytes ([byte[]]@(0xCC))
 foreach($function in @($Module.Functions|Where-Object{-not [bool]$_.IsEntry}|Sort-Object Index)){
  $descriptor=$script:Functions[[string]$function.Name]
  Mark-CodeLabel -Label $descriptor.Label
  $script:ActiveContext=$descriptor.Context
  $script:TempDepth=0
  Emit-Prologue -Context $descriptor.Context -Function $function
  Emit-IRFunctionFromInstructions -Function $function -Prefix ("__ir_fn_{0}" -f $function.Index) -Entry $false
 }
}
if(-not [string]::IsNullOrWhiteSpace($VerifyIRJsonPath)){
 if([string]::IsNullOrWhiteSpace($Output)){throw '-Output is required with -VerifyIRJsonPath.'};$injectOut=[System.IO.Path]::GetFullPath($Output)
 if(Test-Path -LiteralPath $injectOut){throw "IR injection requires a fresh output path; refusing to overwrite $injectOut."}
 if(-not (Test-Path -LiteralPath $VerifyIRJsonPath -PathType Leaf)){throw "IR JSON not found: $VerifyIRJsonPath"}
 $injected=Get-Content -LiteralPath $VerifyIRJsonPath -Raw -Encoding UTF8|ConvertFrom-Json
 foreach($st in @($injected.Structs)){$fieldMap=[System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal);$ordered=[System.Collections.Generic.List[object]]::new();foreach($field in @($st.Fields)){$f0=[pscustomobject]@{Name=[string]$field.Name;Type=[string]$field.Type;Offset=[int]$field.Offset;Size=[int]$field.Size;Alignment=1};$fieldMap.Add($f0.Name,$f0);$ordered.Add($f0)};$script:StructTypes.Add([string]$st.Name,[pscustomobject]@{Name=[string]$st.Name;Fields=$fieldMap;OrderedFields=$ordered;Size=[int]$st.Size;Alignment=[int]$st.Alignment;State='Complete'})}
 $null=Verify-SharnouIR -Module $injected
 if(Test-Path -LiteralPath $injectOut){throw 'IR verification created an executable unexpectedly.'}
 Write-Host 'SharnouIR injection verification: PASS; code generation and PE linking were not entered.';return
}
$script:IRCompileMode=$false
if(-not [string]::IsNullOrWhiteSpace($CompileIRJsonPath)){
 if(-not [string]::IsNullOrWhiteSpace($Source)){throw '-Source must not be provided with -CompileIRJsonPath; IR JSON is the only input.'}
 if([string]::IsNullOrWhiteSpace($OutputExe)){throw '-OutputExe is required with -CompileIRJsonPath.'}
 if(-not [Environment]::Is64BitOperatingSystem){throw 'The Sharnou compiler emits AMD64 PE32+ and requires 64-bit Windows.'}
 if(-not (Test-Path -LiteralPath $CompileIRJsonPath -PathType Leaf)){throw "IR JSON not found: $CompileIRJsonPath"}
 $irFullPath=[System.IO.Path]::GetFullPath($CompileIRJsonPath)
 $outputFullPath=[System.IO.Path]::GetFullPath($OutputExe)
 if([string]::Equals($irFullPath,$outputFullPath,[System.StringComparison]::OrdinalIgnoreCase)){throw 'The output executable must not overwrite the input IR JSON.'}
 if(Test-Path -LiteralPath $outputFullPath){Remove-Item -LiteralPath $outputFullPath -Force}
 try{
  $script:SharnouIR=Get-Content -LiteralPath $irFullPath -Raw -Encoding UTF8|ConvertFrom-Json
  if([string]$script:SharnouIR.IRKind -cne 'ModuleIR' -or [string]$script:SharnouIR.Schema -cne 'SharnouIR.v2'){throw 'CompileIRJsonPath requires a SharnouIR.v2 ModuleIR JSON document.'}
  if([string]$script:SharnouIR.Target.Architecture -cne 'AMD64' -or [string]$script:SharnouIR.Target.ObjectFormat -cne 'PE32+'){throw 'CompileIRJsonPath only accepts AMD64 Windows PE32+ IR.'}
  foreach($st in @($script:SharnouIR.StructLayouts)){
   $fieldMap=[System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
   $ordered=[System.Collections.Generic.List[object]]::new()
   foreach($field in @($st.Fields)){
    $f0=[pscustomobject]@{Name=[string]$field.Name;Type=[string]$field.Type;Offset=[int]$field.Offset;Size=[int]$field.Size;Alignment=[int]$field.Alignment}
    if($fieldMap.ContainsKey($f0.Name)){throw "Duplicate field $($f0.Name) in struct $($st.Name)."}
    $fieldMap.Add($f0.Name,$f0);$ordered.Add($f0)
   }
   if($script:StructTypes.ContainsKey([string]$st.Name)){throw "Duplicate struct layout $($st.Name)."}
   $script:StructTypes.Add([string]$st.Name,[pscustomobject]@{Name=[string]$st.Name;Fields=$fieldMap;OrderedFields=$ordered;Size=[int]$st.Size;Alignment=[int]$st.Alignment;State='Complete'})
  }
  $null=Verify-SharnouIR -Module $script:SharnouIR
 }catch{
  if(Test-Path -LiteralPath $outputFullPath){Remove-Item -LiteralPath $outputFullPath -Force -ErrorAction SilentlyContinue}
  throw ("CompileIRJsonPath rejected input before PE emission: " + $_.Exception.Message)
 }
 $script:IRCompileMode=$true
 $script:SourceDisplay=$irFullPath
 Write-Host ("SharnouIR.v2 verified for AST-free native codegen: {0}" -f $irFullPath)
}else{
if([string]::IsNullOrWhiteSpace($Source) -or [string]::IsNullOrWhiteSpace($Output)){throw 'Both -Source and -Output are required.'}

if (-not [Environment]::Is64BitOperatingSystem) { throw 'The Sharnou compiler emits x64 PE32+ executables and requires 64-bit Windows.' }
$sourceItem = Get-Item -LiteralPath $Source -ErrorAction Stop
if ($sourceItem.PSIsContainer) { throw "Source path is not a file: $Source" }
$sourceFullPath = $sourceItem.FullName; $outputFullPath = [System.IO.Path]::GetFullPath($Output)
if ([string]::Equals($sourceFullPath, $outputFullPath, [System.StringComparison]::OrdinalIgnoreCase)) { throw 'The output path must not overwrite the source file.' }
if (Test-Path -LiteralPath $outputFullPath) { Remove-Item -LiteralPath $outputFullPath -Force }

$script:ScopeBorrowStack = [System.Collections.Generic.List[object]]::new()
$script:StructTypes = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$script:Functions = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$script:Builtins = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$builtinDefinitions = @(
    [pscustomobject]@{ Name = 'sh_abi_nonvolatile_probe'; Builtin = 'AbiNonvolatileProbe'; ParameterTypes = @(); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_string_length'; Builtin = 'StringLength'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'command_line'; Builtin = 'CommandLine'; ParameterTypes = @(); ReturnType = 'String' },
    [pscustomobject]@{ Name = 'read_file'; Builtin = 'ReadFile'; ParameterTypes = @('String'); ReturnType = 'String' },
    [pscustomobject]@{ Name = 'write_file'; Builtin = 'WriteFile'; ParameterTypes = @('String','String'); ReturnType = 'Integer' },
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
    [pscustomobject]@{ Name = 'sh_d3d11_render_demo'; Builtin = 'D3D11RenderDemo'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' }
)
foreach ($definition in $builtinDefinitions) { $script:Builtins.Add($definition.Name, $definition) }
$script:Modules = [System.Collections.Generic.List[object]]::new()
$script:ModuleMap = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
$script:FunctionIndex = 0
$script:SourceDisplay = $sourceFullPath
$rootModule = Load-Module -Path $sourceFullPath -IsRoot $true
for($mi=$script:Modules.Count-1;$mi -ge 0;$mi--){$script:SourceDisplay=$script:Modules[$mi].Path;Collect-StructDeclarations -Module $script:Modules[$mi]}
foreach ($module in $script:Modules) { $script:SourceDisplay = $module.Path; Collect-FunctionHeaders -Module $module }

$script:MainStatements = [System.Collections.Generic.List[object]]::new()
$script:MainContext = [pscustomobject]@{ Name = '__entry'; SlotCount = 0; TempSlots = 0; ScratchPosition = 0; FrameSize = 0; Statements = $script:MainStatements }
$script:Scopes = [System.Collections.Generic.List[object]]::new(); Push-Scope
$script:ActiveContext = $script:MainContext; $script:CurrentFunction = $null; $script:BlockDepth = 0; $script:LoopDepth = 0
foreach ($module in $script:Modules) { Parse-Module -Module $module }

Set-FrameSize -Context $script:MainContext -NodeCount (Get-StatementsNodeCount -Statements $script:MainStatements.ToArray())
foreach ($functionObject in $script:Functions.Values) {
    if ($null -eq $functionObject.Context) { throw "Function '$($functionObject.Name)' was declared but not parsed." }
    Set-FrameSize -Context $functionObject.Context -NodeCount (Get-StatementsNodeCount -Statements $functionObject.BodyStatements -ReturnExpression $functionObject.ReturnExpression)
}


try {
 $script:SharnouIR=ConvertTo-SharnouIR
 $null=Verify-SharnouIR -Module $script:SharnouIR
} catch {
 Write-Host ("SharnouIR construction/verifier stack: " + [string]$_.ScriptStackTrace)
 throw
}
if(-not [string]::IsNullOrWhiteSpace($EmitIRPath)){
 $irDir=[System.IO.Path]::GetDirectoryName([System.IO.Path]::GetFullPath($EmitIRPath));if(-not [string]::IsNullOrEmpty($irDir)){[System.IO.Directory]::CreateDirectory($irDir)|Out-Null}
 $irJson=(Get-IRDump -Module $script:SharnouIR)|ConvertTo-Json -Depth 80
 [System.IO.File]::WriteAllText([System.IO.Path]::GetFullPath($EmitIRPath),$irJson,[System.Text.UTF8Encoding]::new($false))
 Write-Host ("SharnouIR.v2 verified: functions={0}; blocks={1}; dump={2}" -f $script:SharnouIR.Functions.Count,(@($script:SharnouIR.Functions|ForEach-Object{$_.Blocks.Count}|Measure-Object -Sum).Sum),[System.IO.Path]::GetFullPath($EmitIRPath))
}


 $script:IRCompileMode=$true
 $script:SourceDisplay=$sourceFullPath
}
$script:Code = [System.Collections.Generic.List[byte]]::new()
$script:CodeFixups = [System.Collections.Generic.List[object]]::new()
$script:CodeLabels = [System.Collections.Generic.Dictionary[string, int]]::new([System.StringComparer]::Ordinal)
$script:DataItems = [System.Collections.Generic.List[object]]::new()
$script:DataMap = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$script:DataLength = 8 # reserved absolute entry-point anchor, patched by the base-relocation directory
$script:UniqueLabel = 0
$script:EmitLoopStack = [System.Collections.Generic.List[object]]::new()
$script:ActiveFunctionEpilogueLabel = ''

try{Emit-IRModuleFromInstructions -Module $script:SharnouIR}
catch{Write-Host ("Verified SharnouIR native selector stack: "+[string]$_.ScriptStackTrace);throw}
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
$idata = [byte[]]::new(0x800)
# Keep the eight 20-byte IMAGE_IMPORT_DESCRIPTOR rows and null terminator above 0x700.
# The fixed IAT slots occupy 0x70..0x178, so descriptor storage must not overlap them.
$descriptorBase = 0x700
$importDirectorySize = 0xC8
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
    [pscustomobject]@{ Descriptor = 0xA0; Lookup = 0x620; Iat = 0x178; Dll = 'KERNEL32.dll'; Names = @('GetProcessHeap', 'HeapAlloc', 'HeapFree', 'GetCommandLineA', 'RtlMoveMemory', 'lstrlenA') }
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
$script:StdLibIatOffsets = @{
    'GetStdHandle' = [UInt32]0x70; 'WriteFile' = [UInt32]0x78; 'ExitProcess' = [UInt32]0x80; 'wsprintfA' = [UInt32]0x90
    'CreateFileA' = [UInt32]0xA0; 'GetFileSizeEx' = [UInt32]0xA8; 'ReadFile' = [UInt32]0xB0; 'CloseHandle' = [UInt32]0xB8
    'GetModuleHandleA' = [UInt32]0xC0; 'CreateThread' = [UInt32]0xC8; 'WaitForSingleObject' = [UInt32]0xD0; 'CreateMutexA' = [UInt32]0xD8
    'ReleaseMutex' = [UInt32]0xE0; 'CreateWindowExA' = [UInt32]0xF0; 'ShowWindow' = [UInt32]0xF8; 'UpdateWindow' = [UInt32]0x100
    'PeekMessageA' = [UInt32]0x108; 'TranslateMessage' = [UInt32]0x110; 'DispatchMessageA' = [UInt32]0x118; 'DestroyWindow' = [UInt32]0x120
    'D3D11CreateDeviceAndSwapChain' = [UInt32]0x130; 'CreateDXGIFactory' = [UInt32]0x140
    'QueryPerformanceCounter' = [UInt32]0x150; 'QueryPerformanceFrequency' = [UInt32]0x158; 'IsWindow' = [UInt32]0x168
    'GetProcessHeap' = [UInt32]0x178; 'HeapAlloc' = [UInt32]0x180; 'HeapFree' = [UInt32]0x188
    'GetCommandLineA' = [UInt32]0x190; 'RtlMoveMemory' = [UInt32]0x198; 'lstrlenA' = [UInt32]0x1A0
}

# One DIR64 relocation patches the absolute image-base + entry-point pointer at the dynamic .rdata RVA.
$reloc = [byte[]]::new(0x200)
Set-U32 -Buffer $reloc -Offset 0 -Value $dataRva; Set-U32 -Buffer $reloc -Offset 4 -Value 12; Set-U16 -Buffer $reloc -Offset 8 -Value 0xA000; Set-U16 -Buffer $reloc -Offset 10 -Value 0
if ($idata.Length -gt $idataVirtualSpan) { throw 'Generated .idata section exceeds its reserved virtual span.' }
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
Set-U32 -Buffer $image -Offset ($opt + 208) -Value ([UInt32]([long]$idataRva + 0x70)); Set-U32 -Buffer $image -Offset ($opt + 212) -Value 0x140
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
Write-Host 'Sections: .text, .rdata, .idata, .reloc, .pdata, .xdata; imports: KERNEL32.dll, USER32.dll, D3D11.dll, and DXGI.dll'
Write-Host "SHA-256: $sha256"
Write-Warning 'Milestone 6 adds a native D3D11/DXGI solid-clear demo and runtime frame timing. Native rendering must be validated on an interactive Windows desktop. Shader/geometry rendering, device-loss recovery, resize handling, and persistent window/event loops remain unsupported.' 
){
        # A typed null pointer is a valid zero-valued pointer constant. Keep this
        # narrowly constrained: non-zero pointer literals are never sourceable IR.
        if([string]$m.Constant -cne '0'){throw 'IR typed pointer constant must be the canonical null value 0.'}
       }else{
        $constantInfo=Get-PrimitiveTypeInfo -Type ([string]$i.Type)
        if($null -eq $constantInfo -or -not [bool]$constantInfo.Numeric){throw "IR Const type $($i.Type) is not a supported scalar constant type."}
        try{$constantValue=[System.Numerics.BigInteger]::Parse([string]$m.Constant,[System.Globalization.NumberStyles]::Integer,[System.Globalization.CultureInfo]::InvariantCulture)}catch{throw "IR $($i.Type) constant is not a canonical integer."}
        $two=[System.Numerics.BigInteger]::Parse('2',[Globalization.CultureInfo]::InvariantCulture)
        $power=[System.Numerics.BigInteger]::Pow($two,[int]$constantInfo.Size*8)
        if([bool]$constantInfo.Signed){$half=[System.Numerics.BigInteger]::Divide($power,$two);$minimum=[System.Numerics.BigInteger]::Negate($half);$maximum=$half-[System.Numerics.BigInteger]::One}
        else{$minimum=[System.Numerics.BigInteger]::Zero;$maximum=$power-[System.Numerics.BigInteger]::One}
        if($constantValue -lt $minimum -or $constantValue -gt $maximum){throw "IR $($i.Type) constant is outside [$minimum,$maximum]."}
       }
      }

      'Alloca' {if($i.Type -cne ("Ptr<{0}>" -f $m.StorageType)){throw 'IR Alloca storage type mismatch.'}}
      'Phi' {if($ix -ne 0 -or $a.Count -eq 0 -or $i.Type -eq 'Void'){throw 'IR Phi shape/type invalid.'}}
      'Load' {if($a.Count -ne 1 -or $pt -cne [string]$i.Type){throw 'IR Load must read T through Ptr<T>.'};if((Test-IRMetaFlag -Metadata $m -Name 'Dereference')){$guard=$false;for($g=0;$g -lt $ix;$g++){$prior=$b.Instructions[$g];if($prior.Op -eq 'NullCheck' -and @($prior.Operands).Count -eq 1 -and $prior.Operands[0].Id -ceq $a[0].Id){$guard=$true}};if(-not $guard){throw 'IR pointer Load is missing matching NullCheck.'}};if((Test-IRMetaFlag -Metadata $m -Name 'IndexedRead')){$d=$defs[[string]$a[0].Id];$addr=$by[$d.Block].Instructions[$d.Index];if($addr.Op -cne 'IndexAddr' -or -not $addr.Metadata.BoundsGuard){throw 'IR indexed Load is not guarded by IndexAddr.'}}}
     'Store' {$p2=[regex]::Match([string]$(if($a.Count){$a[0].Type}else{''}),'^Ptr<(.+)>$');if($a.Count -ne 2 -or -not $p2.Success -or $p2.Groups[1].Value -cne [string]$a[1].Type){throw ("IR Store pointee/value types mismatch: operand-count={0}, pointer-type=[{1}], value-type=[{2}], pointer-pointee=[{3}]." -f $a.Count,$(if($a.Count){$a[0].Type}else{''}),$(if($a.Count -gt 1){$a[1].Type}else{''}),$p2.Groups[1].Value)};if(Test-IRMetaFlag -Metadata $m -Name 'PointeeStore'){if(-not (Test-IRAddressHasGuard -Block $b -Address $a[0] -BeforeIndex $ix -Definitions $defs)){throw 'IR pointer Store is missing a dominating NullCheck for its dereference address.'};if(-not (Test-IRMetaFlag -Metadata $m -Name 'Guarded')){throw 'IR pointer Store missing guard metadata.'}};if((Test-IRMetaFlag -Metadata $m -Name 'IndexedWrite') -and -not ($m.BoundsGuard -and $m.NullGuard)){throw 'IR indexed Store missing bounds metadata.'}}
     {$_ -in @('Add','Subtract','Multiply','Divide')} {if($a.Count -ne 2 -or $a[0].Type -cne $a[1].Type -or $a[0].Type -cne $i.Type){throw ("IR {0} operand/result mismatch: count={1}, lhs=[{2}], rhs=[{3}], result=[{4}]." -f $op,$a.Count,$(if($a.Count){$a[0].Type}else{''}),$(if($a.Count -gt 1){$a[1].Type}else{''}),$i.Type)};if($op -like 'Logical*' -and $i.Type -cne 'Boolean'){throw 'IR logical op must be Boolean.'}}
     'Compare' {if($a.Count -ne 2 -or $a[0].Type -cne $a[1].Type -or $i.Type -cne 'Boolean'){throw 'IR Compare type mismatch.'}}
     'ToBoolean' {if($a.Count -ne 1 -or $i.Type -cne 'Boolean'){throw 'IR ToBoolean signature mismatch.'}}
     'Not' {if($a.Count -ne 1 -or $a[0].Type -cne 'Boolean' -or $i.Type -cne 'Boolean'){throw 'IR Not must use Boolean.'}}
     'Negate' {if($a.Count -ne 1 -or $a[0].Type -cne $i.Type){throw 'IR Negate type mismatch.'}}
     {$_ -in @('CheckedCast','TruncCast')} {if($a.Count -ne 1 -or -not (Test-NumericType -Type $a[0].Type) -or -not (Test-NumericType -Type $i.Type)){throw 'IR cast requires numeric source and destination.'}}
     'NullCheck' {if($a.Count -ne 1 -or $a[0].Type -notmatch '^Ptr<.+>$' -or $m.Guard -cne 'Null'){throw 'IR NullCheck type/guard invalid.'}}
      'BoundsCheck' {if($a.Count -lt 2 -or $a.Count -gt 3 -or $m.Guard -cne 'Bounds'){throw 'IR BoundsCheck guard invalid.'};if($a[0].Type -notmatch '^(Array|Slice)<.+>$' -and $a[0].Type -cne 'String'){throw 'IR BoundsCheck container is not indexable.'};if(-not (Test-NumericType -Type $a[1].Type) -or ($a.Count -eq 3 -and -not (Test-NumericType -Type $a[2].Type))){throw 'IR BoundsCheck indices must be numeric.'}}
      'IndexAddr' {$cm=[regex]::Match([string]$(if($a.Count){$a[0].Type}else{''}),'^(Array|Slice)<(.+)>$');if($a.Count -ne 2 -or -not $cm.Success -or $i.Type -cne ("Ptr<{0}>" -f $m.ElementType) -or -not ($m.BoundsGuard -and $m.NullGuard)){throw 'IR IndexAddr type/bounds invalid.'};$guard=$false;for($g=0;$g -lt $ix;$g++){$prior=$b.Instructions[$g];if($prior.Op -eq 'BoundsCheck' -and @($prior.Operands).Count -ge 2 -and $prior.Operands[0].Id -ceq $a[0].Id -and $prior.Operands[1].Id -ceq $a[1].Id){$guard=$true}};if(-not $guard){throw 'IR IndexAddr is missing matching BoundsCheck.'}}
     'FieldAddr' {$sm=[regex]::Match([string]$a[0].Type,'^Ptr<(.+)>$');$st=@($Module.Structs|Where-Object{$_.Name -ceq $m.StructType}|Select-Object -First 1);if($a.Count -ne 1 -or -not $sm.Success -or $sm.Groups[1].Value -cne $m.StructType -or $st.Count -ne 1){throw 'IR FieldAddr base struct invalid.'};$field=@($st[0].Fields|Where-Object{$_.Name -ceq $m.FieldName}|Select-Object -First 1);if($field.Count -ne 1 -or [int]$field[0].Offset -ne [int]$m.Offset -or $field[0].Type -cne $m.FieldType -or $i.Type -cne ("Ptr<{0}>" -f $m.FieldType)){throw 'IR FieldAddr differs from struct registry offset/type.'}}
      {$_ -in @('CallDirect','CallSRet')} {
       if($a.Count -ne @($m.ParameterTypes).Count){throw "IR $op argument count mismatch."}
       if($i.Type -cne $m.ReturnType){throw "IR $op result signature mismatch."}
       if([bool]$m.Intrinsic){throw 'IR intrinsic calls must use the typed RuntimeBuiltin opcode.'}
       if(-not $sigs.ContainsKey([string]$m.Callee)){throw 'IR call target missing from module.'}
       $target=$sigs[[string]$m.Callee];$expected=@($target.Parameters|ForEach-Object{$_.Type})
       if($expected.Count -ne $a.Count -or $target.ReturnType -cne $m.ReturnType){throw 'IR call metadata differs from declared function signature.'}
       $byRef=@($m.ByRefParameterIndices)
       for($j=0;$j -lt $a.Count;$j++){
        $expectsByRef=Test-StructType -Type ([string]$expected[$j])
        if([bool]$expectsByRef -ne [bool]($j -in $byRef)){throw "IR call argument $j has an incomplete struct by-reference contract."}
        if($expected[$j] -cne $a[$j].Type -and -not ($j -in $byRef -and $a[$j].Type -ceq ("Ptr<{0}>" -f $expected[$j]))){throw "IR call argument $j differs from declared parameter/reference type."}
        if($j -in $byRef -and -not (Test-StructType -Type ([string]$expected[$j]))){throw "IR call by-reference argument $j must target a struct parameter."}
       }
       foreach($j in $byRef){if([int]$j -lt 0 -or [int]$j -ge $a.Count -or $a[[int]$j].Type -cne ("Ptr<{0}>" -f $expected[[int]$j])){throw "IR call by-reference index $j has no matching typed pointer operand."}}
       $needsHidden=(Test-StructType -Type ([string]$i.Type)) -or (Test-SliceType -Type ([string]$i.Type))
       if(($op -ceq 'CallSRet') -ne [bool]$needsHidden){throw "IR call opcode $op does not match hidden-result ABI for $($i.Type)."}
       if($op -ceq 'CallSRet' -and $needsHidden -and $null -eq (Get-LanguageTypeInfo -Type ([string]$i.Type))){throw 'IR hidden result type is not registered.'}
      }
      'RuntimeBuiltin' {
       $spec=Get-IRBuiltinSpec -Builtin ([string]$m.Builtin)
       if($null -eq $spec -or [string]$m.Callee -cne [string]$spec.Name -or [string]$m.ReturnType -cne [string]$spec.ReturnType -or $i.Type -cne [string]$spec.ReturnType -or -not [bool]$m.Intrinsic -or [string]$m.CallingConvention -cne 'Win64RuntimeBuiltin'){throw 'IR RuntimeBuiltin identity/return/calling-convention mismatch.'}
       if($a.Count -ne @($spec.ParameterTypes).Count -or $a.Count -ne @($m.ParameterTypes).Count){throw 'IR RuntimeBuiltin argument count mismatch.'}
       for($j=0;$j -lt $a.Count;$j++){if([string]$a[$j].Type -cne [string]$spec.ParameterTypes[$j] -or [string]$m.ParameterTypes[$j] -cne [string]$spec.ParameterTypes[$j]){throw "IR RuntimeBuiltin argument $j type mismatch."}}
       $expectedNames=@($spec.RuntimeImports|Sort-Object);$actualNames=@($m.RuntimeImports|Sort-Object)
       if(($expectedNames -join ',') -cne ($actualNames -join ',')){throw 'IR RuntimeBuiltin import closure mismatch.'}
       foreach($api in $expectedNames){if(-not $importNames.Contains([string]$api)){throw "IR RuntimeBuiltin requires absent import $api."}}
      }
      'StringRangeCheck' {if($a.Count -ne 3 -or [string]$a[0].Type -cne 'String' -or -not (Test-NumericType -Type ([string]$a[1].Type)) -or -not (Test-NumericType -Type ([string]$a[2].Type)) -or [string]$m.Guard -cne 'Bounds' -or [string]$m.Operation -cne 'Substring' -or $null -ne $i.Result){throw 'IR StringRangeCheck signature invalid.'}}
     'ArrayAlloc' {$arrayType=[regex]::Match([string]$i.Type,'^Array<(.+)>$');$elementInfo=Get-LanguageTypeInfo -Type ([string]$m.ElementType);if($a.Count -ne 1 -or -not $arrayType.Success -or [string]$m.ElementType -cne [string]$arrayType.Groups[1].Value -or $null -eq $elementInfo -or [int]$elementInfo.Size -lt 1){throw 'IR ArrayAlloc element type/layout mismatch.'}}
      'SliceMake' {if($a.Count -ne 3 -or $i.Type -notmatch '^Slice<.+>$' -or -not $m.BoundsGuard){throw 'IR SliceMake missing bounds metadata.'};$guard=$false;for($g=0;$g -lt $ix;$g++){$prior=$b.Instructions[$g];if($prior.Op -eq 'BoundsCheck' -and @($prior.Operands).Count -eq 3 -and $prior.Operands[0].Id -ceq $a[0].Id -and $prior.Operands[1].Id -ceq $a[1].Id -and $prior.Operands[2].Id -ceq $a[2].Id){$guard=$true}};if(-not $guard){throw 'IR SliceMake is missing matching BoundsCheck.'}}
      'Len' {if($a.Count -ne 1 -or $i.Type -cne 'Integer' -or ($a[0].Type -cne 'String' -and $a[0].Type -notmatch '^(Array|Slice)<.+>$')){throw 'IR Len signature invalid.'}}
     'AggregateInit' {if(@($Module.Structs|Where-Object{$_.Name -ceq [string]$i.Type}).Count -ne 1){throw 'IR AggregateInit target is not a registered struct.'}}
     'StringConcat' {if($a.Count -ne 2 -or $a[0].Type -cne 'String' -or $a[1].Type -cne 'String' -or $i.Type -cne 'String'){throw 'IR StringConcat type mismatch.'}}
      'Substring' {if($a.Count -ne 3 -or $a[0].Type -cne 'String' -or -not (Test-NumericType -Type ([string]$a[1].Type)) -or -not (Test-NumericType -Type ([string]$a[2].Type)) -or $i.Type -cne 'String' -or -not [bool]$m.BoundsGuard){throw 'IR Substring type/bounds metadata mismatch.'};$guard=$false;for($g=0;$g -lt $ix;$g++){$prior=$b.Instructions[$g];if($prior.Op -ceq 'StringRangeCheck' -and @($prior.Operands).Count -eq 3 -and $prior.Operands[0].Id -ceq $a[0].Id -and $prior.Operands[1].Id -ceq $a[1].Id -and $prior.Operands[2].Id -ceq $a[2].Id){$guard=$true}};if(-not $guard){throw 'IR Substring is missing a matching StringRangeCheck.'}}
      'StringIndex' {if($a.Count -ne 2 -or $a[0].Type -cne 'String' -or $i.Type -cne 'UInt8' -or -not $m.BoundsGuard){throw 'IR StringIndex needs bounds metadata.'};$guard=$false;for($g=0;$g -lt $ix;$g++){$prior=$b.Instructions[$g];if($prior.Op -eq 'BoundsCheck' -and @($prior.Operands).Count -ge 2 -and $prior.Operands[0].Id -ceq $a[0].Id -and $prior.Operands[1].Id -ceq $a[1].Id){$guard=$true}};if(-not $guard){throw 'IR StringIndex is missing matching BoundsCheck.'}}
     'Print' {if($a.Count -ne 1 -or $a[0].Type -cne $m.ValueType -or ($a[0].Type -cne 'String' -and $null -eq (Get-PrimitiveTypeInfo -Type ([string]$a[0].Type)))){throw 'IR Print value type mismatch.'}}
    }
    $ix++
   }
   $t=$b.Terminator
   if($t.Op -eq 'CondBr'){$v=$t.Condition;if($null -eq $v -or -not $defs.ContainsKey([string]$v.Id) -or $v.Type -cne 'Boolean' -or $defs[[string]$v.Id].Type -cne 'Boolean'){throw 'IR CondBr condition must be Boolean or normalized 0/1.'};$d=$defs[[string]$v.Id];if($d.Block -eq $b.Label){if($d.Index -ge @($b.Instructions).Count){throw 'IR CondBr value defined after terminator.'}}elseif(-not $dom[$b.Label].Contains($d.Block)){throw 'IR CondBr condition is not dominated.'}}
   if($t.Op -eq 'Ret'){if($fn.ReturnType -eq 'Void'){if($null -ne $t.Operand){throw 'Void IR Ret has a value.'}}else{$v=$t.Operand;if($null -eq $v -or -not $defs.ContainsKey([string]$v.Id) -or $v.Type -cne $fn.ReturnType -or $defs[[string]$v.Id].Type -cne $fn.ReturnType){throw "IR Ret type must equal $($fn.ReturnType)."};$d=$defs[[string]$v.Id];if($d.Block -eq $b.Label){if($d.Index -ge @($b.Instructions).Count){throw 'IR Ret value defined after terminator.'}}elseif(-not $dom[$b.Label].Contains($d.Block)){throw 'IR Ret value definition does not dominate return.'}}}
  }
 }
 return $true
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
    if($script:IRCompileMode -and $null -ne $script:IRRuntimeImportByName){
     $matching=@($script:IRRuntimeImportByName.Values|Where-Object{[int]$_.CanonicalIatRva -eq [int]$TargetRva})
     if($matching.Count -ne 1){throw ("Native IR selector referenced unresolved Win64 import RVA 0x{0:X4}." -f $TargetRva)}
    }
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
function Emit-Win64CallIat {
    param([UInt32] $TargetRva, [object[]] $StackArguments = @())
    if ($StackArguments.Count -gt 12) { throw "Windows x64 IAT calls support at most 12 stack arguments; received $($StackArguments.Count)." }
    # Reserve shadow space plus all stack arguments, rounded to 16 bytes.
    $callFrameSize = Align-Up -Value (0x20 + ($StackArguments.Count * 8)) -Alignment 0x10
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x81, 0xEC))
    Emit-I32 -Value $callFrameSize
    for ($i = 0; $i -lt $StackArguments.Count; $i++) {
        $argument = $StackArguments[$i]
        switch ([string]$argument.Kind) {
            'Immediate' {
                Emit-Bytes -Bytes ([byte[]]@(0x48, 0xB8))
                Emit-Bytes -Bytes ([BitConverter]::GetBytes([Int64]$argument.Value))
            }
            'FrameAddress' { Emit-LeaRaxFrame -SlotPosition ([int]$argument.SlotPosition) }
            'FrameQword' { Emit-LoadRaxFrame -SlotPosition ([int]$argument.SlotPosition) }
            'FrameDword' { Emit-LoadEaxFrame -SlotPosition ([int]$argument.SlotPosition) }
            'DataAddress' { Emit-DataAddress -DataItem $argument.DataItem }
            'CodeAddress' { Emit-LeaRaxCodeLabel -Label ([string]$argument.Label) }
            default { throw "Unsupported Windows x64 stack-argument descriptor kind: '$($argument.Kind)'." }
        }
        Emit-StackArgumentRax -Offset (0x20 + ($i * 8))
    }
    Emit-CallIat -TargetRva $TargetRva
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x81, 0xC4))
    Emit-I32 -Value $callFrameSize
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
    $disp = [long]$SlotPosition - [long]$script:ActiveContext.FrameSize
    if ($disp -ge 0 -or $disp -lt [int]::MinValue) { throw "Invalid stack-frame slot position: $SlotPosition" }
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
function Emit-LoadRdxFrame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8B, 0x95)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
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
    $irSpillBytes=0
    if($script:IRCompileMode -and $null -ne $script:IRCurrentFunction){
        $irSpillBytes=[int]$script:IRTempSpillCount*16
    }
    return [int](0x80 + ([int]$script:ActiveContext.SlotCount * 16) + $irSpillBytes + ($Depth * 16))
}
function Emit-CreateFileForPath {
    param([int] $PathSlot)
    Emit-LoadRaxFrame -SlotPosition $PathSlot
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC1)) # RCX = path
    Emit-Bytes -Bytes ([byte[]]@(0xBA, 0x00, 0x00, 0x00, 0x80)) # GENERIC_READ
    Emit-Bytes -Bytes ([byte[]]@(0x41, 0xB8, 0x01, 0x00, 0x00, 0x00)) # FILE_SHARE_READ
    Emit-Bytes -Bytes ([byte[]]@(0x45, 0x33, 0xC9)) # lpSecurityAttributes = NULL
    Emit-Win64CallIat -TargetRva ([UInt32]0x30A0) -StackArguments @(
        @{ Kind = 'Immediate'; Value = 3 },
        @{ Kind = 'Immediate'; Value = 0x80 },
        @{ Kind = 'Immediate'; Value = 0 }
    ) # CreateFileA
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
function Emit-BuiltinCall {
    param([object] $Node)
    $baseDepth = [int]$script:TempDepth
    $argSlots = [System.Collections.Generic.List[int]]::new()
    switch ($Node.Builtin) {
        'AbiNonvolatileProbe' {
            Emit-NonvolatileRegisterProbe -Node $Node -BaseDepth $baseDepth
            $script:TempDepth = $baseDepth
            return
        }
        'StringLength' {
            Emit-StringExpression -Node $Node.Arguments[0]
            Emit-Bytes -Bytes ([byte[]]@(0x89, 0xD0))
            return
        }
        'CommandLine' {
            $pointerSlot=Get-TempSlotPosition -Depth $baseDepth
            $script:TempDepth=$baseDepth+1
            Emit-Win64CallIat -TargetRva ([UInt32]0x3190) # GetCommandLineA
            Emit-StoreRaxFrame -SlotPosition $pointerSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC1)) # RCX = command line
            Emit-Win64CallIat -TargetRva ([UInt32]0x31A0) # lstrlenA
            Emit-Bytes -Bytes ([byte[]]@(0x89,0xC2)) # EDX = byte length
            Emit-LoadRaxFrame -SlotPosition $pointerSlot
            $script:TempDepth=$baseDepth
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
        'ReadFile' {
            $pathSlot=$argSlots[0]
            $handleSlot=Get-TempSlotPosition -Depth ($baseDepth+1)
            $lengthSlot=Get-TempSlotPosition -Depth ($baseDepth+2)
            $sizeSlot=Get-TempSlotPosition -Depth ($baseDepth+3)
            $bufferSlot=Get-TempSlotPosition -Depth ($baseDepth+4)
            $fileSizeScratch=$script:ActiveContext.ScratchPosition
            $readCountScratch=$script:ActiveContext.ScratchPosition+0x1000
            $script:TempDepth=$baseDepth+5
            Emit-CreateFileForPath -PathSlot $pathSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xF8,0xFF)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
            Emit-StoreRaxFrame -SlotPosition $handleSlot
            Emit-LoadRcxFrame -SlotPosition $handleSlot
            Emit-LeaRdxFrame -SlotPosition $fileSizeScratch
            Emit-Win64CallIat -TargetRva ([UInt32]0x30A8) # GetFileSizeEx
            Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x83,0xBD)); Emit-I32 -Value (Get-FrameDisp -SlotPosition ($fileSizeScratch+4))
            Emit-Bytes -Bytes ([byte[]]@(0x00)); Emit-JumpConditional -ConditionCode 0x85 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x81,0xBD)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $fileSizeScratch)
            Emit-I32 -Value 0x00100000; Emit-JumpConditional -ConditionCode 0x87 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x8B,0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $fileSizeScratch)
            Emit-StoreEaxFrame -SlotPosition $lengthSlot
            Emit-Bytes -Bytes ([byte[]]@(0x83,0xC0,0x01,0x89,0xC0))
            Emit-StoreRaxFrame -SlotPosition $sizeSlot
            Emit-HeapBufferAllocation -ByteCountSlot $sizeSlot
            Emit-StoreRaxFrame -SlotPosition $bufferSlot
            Emit-LoadRcxFrame -SlotPosition $handleSlot
            Emit-LoadRdxFrame -SlotPosition $bufferSlot
            Emit-LoadEaxFrame -SlotPosition $lengthSlot
            Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC0))
            Emit-LeaR9Frame -SlotPosition $readCountScratch
            Emit-Win64CallIat -TargetRva ([UInt32]0x30B0) -StackArguments @(@{Kind='Immediate';Value=0}) # ReadFile
            Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x8B,0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $readCountScratch)
            Emit-StoreEaxFrame -SlotPosition $lengthSlot
            Emit-LoadRaxFrame -SlotPosition $bufferSlot
            Emit-LoadEdxFrame -SlotPosition $lengthSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xD2,0x48,0x01,0xD0,0xC6,0x00,0x00))
            Emit-LoadRcxFrame -SlotPosition $handleSlot
            Emit-Win64CallIat -TargetRva ([UInt32]0x30B8) # CloseHandle
            Emit-LoadRaxFrame -SlotPosition $bufferSlot
            Emit-LoadEdxFrame -SlotPosition $lengthSlot
            $script:TempDepth=$baseDepth
            return
        }
        'WriteFile' {
            $pathSlot=$argSlots[0]; $contentSlot=$argSlots[1]
            $handleSlot=Get-TempSlotPosition -Depth ($baseDepth+2)
            $writtenScratch=$script:ActiveContext.ScratchPosition+0x1000
            $script:TempDepth=$baseDepth+3
            Emit-LoadRaxFrame -SlotPosition $pathSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC1,0xBA,0x00,0x00,0x00,0x40,0x45,0x33,0xC0,0x45,0x33,0xC9))
            Emit-Win64CallIat -TargetRva ([UInt32]0x30A0) -StackArguments @(
                @{Kind='Immediate';Value=2},
                @{Kind='Immediate';Value=0x80},
                @{Kind='Immediate';Value=0}
            ) # CreateFileA, CREATE_ALWAYS
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xF8,0xFF)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
            Emit-StoreRaxFrame -SlotPosition $handleSlot
            Emit-LoadRcxFrame -SlotPosition $handleSlot
            Emit-LoadRdxFrame -SlotPosition $contentSlot
            Emit-LoadEaxFrame -SlotPosition ($contentSlot+8)
            Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC0))
            Emit-LeaR9Frame -SlotPosition $writtenScratch
            Emit-Win64CallIat -TargetRva ([UInt32]0x3078) -StackArguments @(@{Kind='Immediate';Value=0}) # WriteFile
            Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
            Emit-LoadRcxFrame -SlotPosition $handleSlot
            Emit-Win64CallIat -TargetRva ([UInt32]0x30B8) # CloseHandle
            Emit-Bytes -Bytes ([byte[]]@(0x8B,0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $writtenScratch)
            $script:TempDepth=$baseDepth
            return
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
            Emit-Win64CallIat -TargetRva ([UInt32]0x30B0) -StackArguments @(
                @{ Kind = 'Immediate'; Value = 0 }
            ) # ReadFile; Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failRead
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
            Emit-Win64CallIat -TargetRva ([UInt32]0x30B0) -StackArguments @(
                @{ Kind = 'Immediate'; Value = 0 }
            ) # ReadFile; Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failRead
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
            Emit-Win64CallIat -TargetRva ([UInt32]0x30F0) -StackArguments @(
                @{ Kind = 'Immediate'; Value = -2147483648 },
                @{ Kind = 'Immediate'; Value = -2147483648 },
                @{ Kind = 'Immediate'; Value = 320 },
                @{ Kind = 'Immediate'; Value = 240 },
                @{ Kind = 'Immediate'; Value = 0 },
                @{ Kind = 'Immediate'; Value = 0 },
                @{ Kind = 'FrameQword'; SlotPosition = $instanceSlot },
                @{ Kind = 'Immediate'; Value = 0 }
            ) # CreateWindowExA; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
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
    Emit-Win64CallIat -TargetRva ([UInt32]0x3108) -StackArguments @(
        @{ Kind = 'Immediate'; Value = 1 }
    ) # PeekMessageA; Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $noneLabel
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
    Emit-Win64CallIat -TargetRva ([UInt32]0x3108) -StackArguments @(
        @{ Kind = 'Immediate'; Value = 1 }
    ) # PeekMessageA; Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $checkWindow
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
    Emit-Bytes -Bytes ([byte[]]@(0x33, 0xC9, 0x48, 0x83, 0xEC, 0x20)); Emit-CallIat -TargetRva ([UInt32]0x30C0); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x20)) # GetModuleHandleA(NULL)
    Emit-StoreRaxFrame -SlotPosition ($scratch + 0xD0) # hInstance
    Emit-Bytes -Bytes ([byte[]]@(0x33, 0xC9)); Emit-DataAddress -DataItem (Register-DataConstant -Value 'STATIC'); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC2))
    Emit-LoadRaxFrame -SlotPosition $titleSlot; Emit-Bytes -Bytes ([byte[]]@(0x49, 0x89, 0xC0))
    Emit-Bytes -Bytes ([byte[]]@(0x41, 0xB9, 0x00, 0x00, 0xCF, 0x10)) # WS_OVERLAPPEDWINDOW | WS_VISIBLE
    Emit-Win64CallIat -TargetRva ([UInt32]0x30F0) -StackArguments @(
        @{ Kind = 'Immediate'; Value = -2147483648 },
        @{ Kind = 'Immediate'; Value = -2147483648 },
        @{ Kind = 'Immediate'; Value = 960 },
        @{ Kind = 'Immediate'; Value = 540 },
        @{ Kind = 'Immediate'; Value = 0 },
        @{ Kind = 'Immediate'; Value = 0 },
        @{ Kind = 'FrameQword'; SlotPosition = ($scratch + 0xD0) },
        @{ Kind = 'Immediate'; Value = 0 }
    ); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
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
    Emit-Win64CallIat -TargetRva ([UInt32]0x3130) -StackArguments @(
        @{ Kind = 'Immediate'; Value = 0 },
        @{ Kind = 'Immediate'; Value = 0 },
        @{ Kind = 'Immediate'; Value = 7 },
        @{ Kind = 'FrameAddress'; SlotPosition = $scratch },
        @{ Kind = 'FrameAddress'; SlotPosition = $swapSlot },
        @{ Kind = 'FrameAddress'; SlotPosition = $deviceSlot },
        @{ Kind = 'FrameAddress'; SlotPosition = $featureSlot },
        @{ Kind = 'FrameAddress'; SlotPosition = $contextSlot }
    ); Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x89 -Label $deviceCreated
    Mark-CodeLabel -Label $hardwareFailed
    # Retry using the built-in WARP software rasterizer when hardware initialization fails.
    foreach ($slot in @($swapSlot, $deviceSlot, $contextSlot)) { Emit-StoreZero64Frame -SlotPosition $slot }
    Emit-Bytes -Bytes ([byte[]]@(0x33, 0xC9, 0xBA, 0x05, 0x00, 0x00, 0x00, 0x45, 0x33, 0xC0, 0x45, 0x33, 0xC9))
    Emit-Win64CallIat -TargetRva ([UInt32]0x3130) -StackArguments @(
        @{ Kind = 'Immediate'; Value = 0 },
        @{ Kind = 'Immediate'; Value = 0 },
        @{ Kind = 'Immediate'; Value = 7 },
        @{ Kind = 'FrameAddress'; SlotPosition = $scratch },
        @{ Kind = 'FrameAddress'; SlotPosition = $swapSlot },
        @{ Kind = 'FrameAddress'; SlotPosition = $deviceSlot },
        @{ Kind = 'FrameAddress'; SlotPosition = $featureSlot },
        @{ Kind = 'FrameAddress'; SlotPosition = $contextSlot }
    ); Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x88 -Label $failLabel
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
    Emit-Win64CallIat -TargetRva ([UInt32]0x3078) -StackArguments @(
        @{ Kind = 'Immediate'; Value = 0 }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
    Emit-LoadEaxFrame -SlotPosition $bytesWrittenSlot; Emit-Bytes -Bytes ([byte[]]@(0x3B, 0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $formatLengthSlot); Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    Emit-LoadEaxFrame -SlotPosition $frameCountSlot
}
function Emit-ThreadSyncCore {
    param([int] $BaseDepth)
    $threadSlot = Get-TempSlotPosition -Depth $BaseDepth; $mutexSlot = Get-TempSlotPosition -Depth ($BaseDepth + 1)
    $threadFail = New-UniqueLabel -Prefix 'thread_sync_thread_fail'; $mutexFail = New-UniqueLabel -Prefix 'thread_sync_mutex_fail'; $mutexWaitFail = New-UniqueLabel -Prefix 'thread_sync_mutex_wait_fail'; $releaseFail = New-UniqueLabel -Prefix 'thread_sync_release_fail'; $done = New-UniqueLabel -Prefix 'thread_sync_done'
    Emit-Bytes -Bytes ([byte[]]@(0x33, 0xC9, 0x33, 0xD2)); Emit-LeaR8CodeLabel -Label '__sharnou_worker'; Emit-Bytes -Bytes ([byte[]]@(0x45, 0x33, 0xC9))
    Emit-Win64CallIat -TargetRva ([UInt32]0x30C8) -StackArguments @(
        @{ Kind = 'Immediate'; Value = 0 },
        @{ Kind = 'FrameAddress'; SlotPosition = $script:ActiveContext.ScratchPosition }
    ) # CreateThread; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $threadFail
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
function Emit-ExtendPrimitiveToRax {
    param([string] $Type)
    $info = Get-PrimitiveTypeInfo -Type $Type
    if ($null -eq $info -or $info.Boolean) { throw "Cannot extend non-numeric primitive type '$Type'." }
    switch ($info.Size) {
        1 { if ($info.Signed) { Emit-Bytes -Bytes ([byte[]]@(0x48,0x0F,0xBE,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0xB6,0xC0)) } }
        2 { if ($info.Signed) { Emit-Bytes -Bytes ([byte[]]@(0x48,0x0F,0xBF,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0xB7,0xC0)) } }
        4 { if ($info.Signed) { Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x89,0xC0)) } }
        8 { }
    }
}
function Emit-NormalizePrimitiveEax {
    param([string] $Type)
    $info = Get-PrimitiveTypeInfo -Type $Type
    if ($null -eq $info -or $info.Size -eq 8 -or $info.Boolean) { return }
    switch ($info.Size) {
        1 { if ($info.Signed) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0xBE,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0xB6,0xC0)) } }
        2 { if ($info.Signed) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0xBF,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0xB7,0xC0)) } }
        4 { }
    }
}
function Emit-CastExpression {
    param([object] $Node)
    $sourceType = [string]$Node.Operand.Type
    $targetType = [string]$Node.Type
    $sourceInfo = Get-PrimitiveTypeInfo -Type $sourceType
    $targetInfo = Get-PrimitiveTypeInfo -Type $targetType
    if ($null -eq $sourceInfo -or $null -eq $targetInfo -or -not $sourceInfo.Numeric -or -not $targetInfo.Numeric) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Internal cast lowering received a non-numeric type.'
    }

    # Preserve the source value in RAX, sign/zero extend it to its declared
    # width, and only emit a range guard when the target cannot represent every
    # value of the source type. In particular, Int64 -> Int64 is an identity
    # operation: comparing against +2^63 with a signed JGE would reject every
    # non-negative Int64 value because that bit pattern is Int64.MinValue.
    Emit-IntegerExpression -Node $Node.Operand
    Emit-ExtendPrimitiveToRax -Type $sourceType

    if (-not [bool]$Node.Value) {
        $sourceBits = [int]($sourceInfo.Size * 8)
        $targetBits = [int]($targetInfo.Size * 8)

        if ($targetInfo.Signed) {
            if ($sourceInfo.Signed) {
                if ($sourceBits -gt $targetBits) {
                    $minimum = -([System.Numerics.BigInteger]::One -shl ($targetBits - 1))
                    $maximumExclusive = ([System.Numerics.BigInteger]::One -shl ($targetBits - 1))
                    Emit-Bytes -Bytes ([byte[]]@(0x48,0xBA))
                    Emit-Bytes -Bytes ([BitConverter]::GetBytes([Int64]$minimum))
                    Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xD0)) # cmp rax,rdx
                    Emit-JumpConditional -ConditionCode 0x8C -Label '__runtime_fail' # jl
                    Emit-Bytes -Bytes ([byte[]]@(0x48,0xBA))
                    Emit-Bytes -Bytes ([BitConverter]::GetBytes([UInt64]$maximumExclusive))
                    Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xD0))
                    Emit-JumpConditional -ConditionCode 0x8D -Label '__runtime_fail' # jge
                }
            } elseif ($sourceBits -ge $targetBits) {
                # Unsigned -> signed: upper bound is exclusive and must be
                # compared unsigned, including UInt64 -> Int64.
                $maximumExclusive = [UInt64]([System.Numerics.BigInteger]::One -shl ($targetBits - 1))
                Emit-Bytes -Bytes ([byte[]]@(0x48,0xBA))
                Emit-Bytes -Bytes ([BitConverter]::GetBytes($maximumExclusive))
                Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xD0))
                Emit-JumpConditional -ConditionCode 0x83 -Label '__runtime_fail' # jae
            }
        } else {
            if ($sourceInfo.Signed) {
                Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
                Emit-JumpConditional -ConditionCode 0x88 -Label '__runtime_fail' # js
            }
            if ($sourceBits -gt $targetBits) {
                # A wider source may exceed the target's unsigned range.
                $limit = [UInt64]([System.Numerics.BigInteger]::One -shl $targetBits)
                Emit-Bytes -Bytes ([byte[]]@(0x48,0xBA))
                Emit-Bytes -Bytes ([BitConverter]::GetBytes($limit))
                Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xD0))
                Emit-JumpConditional -ConditionCode 0x83 -Label '__runtime_fail' # jae
            }
        }
    }

    # Narrow truncating casts intentionally keep the low bits; extending to the
    # target width produces the canonical signed or unsigned RAX representation.
    Emit-ExtendPrimitiveToRax -Type $targetType
}
function Emit-HeapBufferAllocation {
    param([int] $ByteCountSlot)
    Emit-Win64CallIat -TargetRva ([UInt32]0x3178) # GetProcessHeap
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC1,0xBA,0x08,0x00,0x00,0x00))
    Emit-LoadRaxFrame -SlotPosition $ByteCountSlot
    Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC0))
    Emit-Win64CallIat -TargetRva ([UInt32]0x3180) # HeapAlloc
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
}
function Emit-ArrayExpression {
    param([object] $Node)
    if ($Node.Kind -ne 'NewArray' -or -not (Test-ArrayType -Type $Node.Type)) { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Internal array allocation node is invalid.' }
    $baseDepth = [int]$script:TempDepth
    $lengthSlot = Get-TempSlotPosition -Depth $baseDepth
    $sizeSlot = Get-TempSlotPosition -Depth ($baseDepth + 1)
    $script:TempDepth = $baseDepth + 2
    Emit-IntegerExpression -Node $Node.Operand
    $lengthInfo = Get-PrimitiveTypeInfo -Type $Node.Operand.Type
    if ($lengthInfo.Signed) { Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0)); Emit-JumpConditional -ConditionCode 0x88 -Label '__runtime_fail' }
    Emit-StoreEaxFrame -SlotPosition $lengthSlot
    if ((Get-ArrayElementType -Type $Node.Type) -eq 'Int64') { Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xC0,0x48,0xC1,0xE0,0x03)) }
    else { Emit-Bytes -Bytes ([byte[]]@(0x89,0xC0)) }
    $nonZero = New-UniqueLabel -Prefix 'array_nonzero_size'
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x85 -Label $nonZero
    Emit-Bytes -Bytes ([byte[]]@(0x48,0xC7,0xC0,0x01,0x00,0x00,0x00))
    Mark-CodeLabel -Label $nonZero
    Emit-StoreRaxFrame -SlotPosition $sizeSlot
    Emit-HeapBufferAllocation -ByteCountSlot $sizeSlot
    Emit-LoadEdxFrame -SlotPosition $lengthSlot
    $script:TempDepth = $baseDepth
}
function Emit-IndexExpression {
    param([object] $Node)
    if($Node.Left.Type -eq 'String'){
        $baseDepth=[int]$script:TempDepth
        $pointerSlot=Get-TempSlotPosition -Depth $baseDepth
        $lengthSlot=Get-TempSlotPosition -Depth ($baseDepth+1)
        $indexSlot=Get-TempSlotPosition -Depth ($baseDepth+2)
        $script:TempDepth=$baseDepth+3
        Emit-StringExpression -Node $Node.Left
        Emit-StoreRaxFrame -SlotPosition $pointerSlot;Emit-StoreEdxFrame -SlotPosition $lengthSlot
        Emit-IntegerExpression -Node $Node.Right
        $indexInfo=Get-PrimitiveTypeInfo -Type $Node.Right.Type
        if($indexInfo.Signed){Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0));Emit-JumpConditional -ConditionCode 0x88 -Label '__runtime_fail'}
        Emit-StoreEaxFrame -SlotPosition $indexSlot
        Emit-Bytes -Bytes ([byte[]]@(0x3B,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition $lengthSlot)
        Emit-JumpConditional -ConditionCode 0x83 -Label '__runtime_fail'
        Emit-LoadRcxFrame -SlotPosition $pointerSlot;Emit-LoadEaxFrame -SlotPosition $indexSlot
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xC0,0x0F,0xB6,0x04,0x01))
        $script:TempDepth=$baseDepth
        return
    }
    $elementType=Get-DescriptorElementType -Type $Node.Left.Type
    if($null -eq $elementType){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Index expression requires an array or slice descriptor.'}
    Emit-IndexAddress -Node $Node
    Emit-LoadPrimitiveAtAddress -Type $elementType
}
function Emit-ArrayIndexAssignment {
    param([object] $Statement)
    $baseDepth=[int]$script:TempDepth
    $addressSlot=Get-TempSlotPosition -Depth $baseDepth
    $valueSlot=Get-TempSlotPosition -Depth ($baseDepth+1)
    $script:TempDepth=$baseDepth+2
    $indexNode=New-AstNode -Kind 'Index' -Type (Get-DescriptorElementType -Type $Statement.Type) -Left $Statement.Expression -Right $Statement.IndexExpression -Line $Statement.Line -Column $Statement.Column
    Emit-IndexAddress -Node $indexNode
    Emit-StoreRaxFrame -SlotPosition $addressSlot
    Emit-IntegerExpression -Node $Statement.ValueExpression
    Emit-StoreRaxFrame -SlotPosition $valueSlot
    Emit-LoadRaxFrame -SlotPosition $addressSlot
    Emit-StorePrimitiveAtAddress -Type (Get-DescriptorElementType -Type $Statement.Type) -ValueSlot $valueSlot
    $script:TempDepth=$baseDepth
}

function Emit-DescriptorExpression {
 param([object] $Node)
 if((Test-ArrayType -Type $Node.Type) -or (Test-SliceType -Type $Node.Type)){
  if($Node.Kind -eq 'NewArray'){Emit-ArrayExpression -Node $Node;return}
  if($Node.Kind -eq 'SliceRange'){Emit-SliceRangeExpression -Node $Node;return}
  if($Node.Kind -eq 'Variable'){
   $slot=0x80+([int]$Node.Slot*16)
   if([bool]$Node.ByReference){
    Emit-LoadRaxFrame -SlotPosition $slot
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x8B,0x08,0x8B,0x50,0x08,0x48,0x89,0xC8))
   }else{
    Emit-LoadRaxFrame -SlotPosition $slot;Emit-LoadEdxFrame -SlotPosition ($slot+8)
   }
   return
  }
 }
 Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Descriptor expression requires a named array/slice, allocation or slice-range value.'
}
function Emit-DescriptorAddress {
 param([object] $Node)
 if($Node.Kind -ne 'Variable' -or -not (Test-DescriptorType -Type $Node.Type)){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Internal descriptor arguments must be named Byte[], Int64[] or Slice<T> bindings.'}
 $slot=0x80+([int]$Node.Slot*16)
 if([bool]$Node.ByReference){Emit-LoadRaxFrame -SlotPosition $slot}else{Emit-LeaRaxFrame -SlotPosition $slot}
}
function Emit-SliceRangeExpression {
 param([object] $Node)
 $baseDepth=[int]$script:TempDepth
 $ptrSlot=Get-TempSlotPosition -Depth $baseDepth
 $lenSlot=Get-TempSlotPosition -Depth ($baseDepth+1)
 $startSlot=Get-TempSlotPosition -Depth ($baseDepth+2)
 $endSlot=Get-TempSlotPosition -Depth ($baseDepth+3)
 $script:TempDepth=$baseDepth+4
 Emit-DescriptorExpression -Node $Node.Left
 Emit-StoreRaxFrame -SlotPosition $ptrSlot;Emit-StoreEdxFrame -SlotPosition $lenSlot
 Emit-IntegerExpression -Node $Node.Arguments[0]
 $startInfo=Get-PrimitiveTypeInfo -Type $Node.Arguments[0].Type
 if($startInfo.Signed){Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0));Emit-JumpConditional -ConditionCode 0x88 -Label '__runtime_fail'}
 Emit-StoreEaxFrame -SlotPosition $startSlot
 Emit-IntegerExpression -Node $Node.Arguments[1]
 $endInfo=Get-PrimitiveTypeInfo -Type $Node.Arguments[1].Type
 if($endInfo.Signed){Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0));Emit-JumpConditional -ConditionCode 0x88 -Label '__runtime_fail'}
 Emit-StoreEaxFrame -SlotPosition $endSlot
 # Reject start > end (unsigned) and end > source length.
 Emit-LoadEaxFrame -SlotPosition $startSlot
 Emit-Bytes -Bytes ([byte[]]@(0x3B,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition $endSlot)
 Emit-JumpConditional -ConditionCode 0x87 -Label '__runtime_fail'
 Emit-LoadEaxFrame -SlotPosition $endSlot
 Emit-Bytes -Bytes ([byte[]]@(0x3B,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition $lenSlot)
 Emit-JumpConditional -ConditionCode 0x87 -Label '__runtime_fail'
 # Advance the data pointer by start * element-size and return the subrange length.
 Emit-LoadRaxFrame -SlotPosition $ptrSlot
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0x8D));Emit-I32 -Value (Get-FrameDisp -SlotPosition $startSlot)
 if((Get-SliceElementType -Type $Node.Type) -eq 'Int64'){Emit-Bytes -Bytes ([byte[]]@(0x48,0xC1,0xE1,0x03))}
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x01,0xC8))
 # Preserve the adjusted pointer before loading the length into EAX.
 Emit-StoreRaxFrame -SlotPosition $ptrSlot
 Emit-LoadEaxFrame -SlotPosition $endSlot
 Emit-Bytes -Bytes ([byte[]]@(0x2B,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition $startSlot)
 Emit-Bytes -Bytes ([byte[]]@(0x89,0xC2))
 Emit-LoadRaxFrame -SlotPosition $ptrSlot
 $script:TempDepth=$baseDepth
}
function Emit-IndexAddress {
 param([object] $Node)
 if($Node.Left.Type -eq 'String'){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Strings are immutable and do not expose addressable element storage.'}
 if(-not (Test-DescriptorType -Type $Node.Left.Type)){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Addressable indexing requires a Byte[], Int64[] or Slice<T> descriptor.'}
 $baseDepth=[int]$script:TempDepth
 $ptrSlot=Get-TempSlotPosition -Depth $baseDepth
 $lenSlot=Get-TempSlotPosition -Depth ($baseDepth+1)
 $idxSlot=Get-TempSlotPosition -Depth ($baseDepth+2)
 $script:TempDepth=$baseDepth+3
 Emit-DescriptorExpression -Node $Node.Left
 Emit-StoreRaxFrame -SlotPosition $ptrSlot;Emit-StoreEdxFrame -SlotPosition $lenSlot
 Emit-IntegerExpression -Node $Node.Right
 $indexInfo=Get-PrimitiveTypeInfo -Type $Node.Right.Type
 if($indexInfo.Signed){Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0));Emit-JumpConditional -ConditionCode 0x88 -Label '__runtime_fail'}
 Emit-StoreEaxFrame -SlotPosition $idxSlot
 Emit-Bytes -Bytes ([byte[]]@(0x3B,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition $lenSlot)
 Emit-JumpConditional -ConditionCode 0x83 -Label '__runtime_fail'
 Emit-LoadRaxFrame -SlotPosition $ptrSlot
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0x8D));Emit-I32 -Value (Get-FrameDisp -SlotPosition $idxSlot)
 if((Get-DescriptorElementType -Type $Node.Left.Type) -eq 'Int64'){Emit-Bytes -Bytes ([byte[]]@(0x48,0xC1,0xE1,0x03))}
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x01,0xC8))
 $script:TempDepth=$baseDepth
}
function Emit-LValueAddress {
 param([object] $Node)
 switch($Node.Kind){
  'Variable' {
   if([bool]$Node.ByReference){Emit-LoadRaxFrame -SlotPosition (0x80+([int]$Node.Slot*16))}
   else{Emit-LeaRaxFrame -SlotPosition (0x80+([int]$Node.Slot*16))}
   return
  }
  'StructField' {
   Emit-LValueAddress -Node $Node.Left
   if([int]$Node.Value -ne 0){Emit-Bytes -Bytes ([byte[]]@(0x48,0x05));Emit-I32 -Value ([int]$Node.Value)}
   return
  }
  'Dereference' {
   Emit-IntegerExpression -Node $Node.Operand
   Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
   Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
   return
  }
  'Index' { Emit-IndexAddress -Node $Node;return }
  default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Expression kind '{0}' is not an addressable lvalue." -f $Node.Kind) }
 }
}
function Emit-LoadPrimitiveAtAddress {
 param([string] $Type)
 $info=Get-PrimitiveTypeInfo -Type $Type
 if($null -eq $info){Throw-SourceError -Line 1 -Column 1 -Message ("Cannot load non-primitive '{0}' through a scalar pointer." -f $Type)}
 Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC2))
 if($info.Size -eq 8){Emit-Bytes -Bytes ([byte[]]@(0x49,0x8B,0x02))}
 elseif($info.Size -eq 4){if($info.Signed){Emit-Bytes -Bytes ([byte[]]@(0x41,0x8B,0x02,0x48,0x63,0xC0))}else{Emit-Bytes -Bytes ([byte[]]@(0x41,0x8B,0x02))}}
 elseif($info.Size -eq 2){if($info.Signed){Emit-Bytes -Bytes ([byte[]]@(0x41,0x0F,0xBF,0x02))}else{Emit-Bytes -Bytes ([byte[]]@(0x41,0x0F,0xB7,0x02))}}
 else{if($info.Signed){Emit-Bytes -Bytes ([byte[]]@(0x41,0x0F,0xBE,0x02))}else{Emit-Bytes -Bytes ([byte[]]@(0x41,0x0F,0xB6,0x02))}}
}
function Emit-StorePrimitiveAtAddress {
 param([string] $Type,[int] $ValueSlot)
 $info=Get-PrimitiveTypeInfo -Type $Type
 if($null -eq $info){Throw-SourceError -Line 1 -Column 1 -Message ("Cannot store non-primitive '{0}' through a scalar pointer." -f $Type)}
 Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC2))
 Emit-LoadRaxFrame -SlotPosition $ValueSlot
 if($info.Size -eq 8){Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0x02))}
 elseif($info.Size -eq 4){Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0x02))}
 elseif($info.Size -eq 2){Emit-Bytes -Bytes ([byte[]]@(0x66,0x41,0x89,0x02))}
 else{Emit-Bytes -Bytes ([byte[]]@(0x41,0x88,0x02))}
}
function Emit-StructAddress {
 param([object] $Node)
 if(-not (Test-StructType -Type $Node.Type)){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Expected an addressable struct lvalue.'}
 Emit-LValueAddress -Node $Node
}
function Emit-StructFieldRead {
 param([object] $Node)
 $info=Get-PrimitiveTypeInfo -Type $Node.Type
 if($null -eq $info){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Struct field read requires a primitive leaf field.'}
 Emit-LValueAddress -Node $Node;Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC2))
 if($info.Size -eq 8){Emit-Bytes -Bytes ([byte[]]@(0x49,0x8B,0x02))}
 elseif($info.Size -eq 4){Emit-Bytes -Bytes ([byte[]]@(0x41,0x8B,0x02))}
 elseif($info.Size -eq 2){if($info.Signed){Emit-Bytes -Bytes ([byte[]]@(0x41,0x0F,0xBF,0x02))}else{Emit-Bytes -Bytes ([byte[]]@(0x41,0x0F,0xB7,0x02))}}
 else{if($info.Signed){Emit-Bytes -Bytes ([byte[]]@(0x41,0x0F,0xBE,0x02))}else{Emit-Bytes -Bytes ([byte[]]@(0x41,0x0F,0xB6,0x02))}}
}
function Emit-StoreRaxAtStructAddress {
 param([object] $Target,[string] $Type,[int] $ValueTempPosition)
 $info=Get-PrimitiveTypeInfo -Type $Type
 if($null -eq $info){Throw-SourceError -Line $Target.Line -Column $Target.Column -Message 'Struct field assignment target must be primitive.'}
 Emit-LValueAddress -Node $Target;Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC2));Emit-LoadRaxFrame -SlotPosition $ValueTempPosition
 if($info.Size -eq 8){Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0x02))}
 elseif($info.Size -eq 4){Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0x02))}
 elseif($info.Size -eq 2){Emit-Bytes -Bytes ([byte[]]@(0x66,0x41,0x89,0x02))}
 else{Emit-Bytes -Bytes ([byte[]]@(0x41,0x88,0x02))}
}
function Emit-StructZeroAtAddress {
 param([object] $Target,[int] $Size)
 Emit-StructAddress -Node $Target;Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC2));$off=0;$left=$Size
 while($left -gt 0){
  if($left -ge 8){Emit-Bytes -Bytes ([byte[]]@(0x49,0xC7,0x82));Emit-I32 -Value $off;Emit-I32 -Value 0;$off+=8;$left-=8}
  elseif($left -ge 4){Emit-Bytes -Bytes ([byte[]]@(0x41,0xC7,0x82));Emit-I32 -Value $off;Emit-I32 -Value 0;$off+=4;$left-=4}
  elseif($left -ge 2){Emit-Bytes -Bytes ([byte[]]@(0x66,0x41,0xC7,0x82));Emit-I32 -Value $off;Emit-Bytes -Bytes ([byte[]]@(0,0));$off+=2;$left-=2}
  else{Emit-Bytes -Bytes ([byte[]]@(0x41,0xC6,0x82));Emit-I32 -Value $off;Emit-Bytes -Bytes ([byte[]]@(0));$off++;$left--}
 }
}
function Emit-StructCopyPointers {
 param([int] $Size,[int] $DestinationTemp,[int] $SourceTemp)
 Emit-LoadRaxFrame -SlotPosition $DestinationTemp;Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC2))
 Emit-LoadRaxFrame -SlotPosition $SourceTemp;Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC3))
 $off=0;$left=$Size
 while($left -gt 0){
  if($left -ge 8){Emit-Bytes -Bytes ([byte[]]@(0x49,0x8B,0x83));Emit-I32 -Value $off;Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0x82));Emit-I32 -Value $off;$off+=8;$left-=8}
  elseif($left -ge 4){Emit-Bytes -Bytes ([byte[]]@(0x41,0x8B,0x83));Emit-I32 -Value $off;Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0x82));Emit-I32 -Value $off;$off+=4;$left-=4}
  elseif($left -ge 2){Emit-Bytes -Bytes ([byte[]]@(0x41,0x0F,0xB7,0x83));Emit-I32 -Value $off;Emit-Bytes -Bytes ([byte[]]@(0x66,0x41,0x89,0x82));Emit-I32 -Value $off;$off+=2;$left-=2}
  else{Emit-Bytes -Bytes ([byte[]]@(0x41,0x0F,0xB6,0x83));Emit-I32 -Value $off;Emit-Bytes -Bytes ([byte[]]@(0x41,0x88,0x82));Emit-I32 -Value $off;$off++;$left--}
 }
}
function Emit-StructCopy {
 param([object] $Destination,[object] $Source,[string] $Type)
 $layout=$script:StructTypes[$Type];$base=[int]$script:TempDepth
 Emit-StructAddress -Node $Destination;Emit-StoreRaxFrame -SlotPosition (Get-TempSlotPosition -Depth $base);$script:TempDepth++
 Emit-StructAddress -Node $Source;Emit-StoreRaxFrame -SlotPosition (Get-TempSlotPosition -Depth $script:TempDepth);$script:TempDepth++
 Emit-StructCopyPointers -Size ([int]$layout.Size) -DestinationTemp (Get-TempSlotPosition -Depth $base) -SourceTemp (Get-TempSlotPosition -Depth ($base+1))
 $script:TempDepth=$base
}
function Emit-StructInitialize {
 param([object] $Target,[object] $Literal)
 $layout=$script:StructTypes[$Target.Type];Emit-StructZeroAtAddress -Target $Target -Size ([int]$layout.Size)
 foreach($item in $Literal.Arguments){
  $parentOffset=0;if($Target.Kind -eq 'StructField'){$parentOffset=[int]$Target.Value}
  $fieldTarget=New-AstNode -Kind 'StructField' -Type $item.Type -Name $Target.Name -Slot $Target.Slot -Value ([int]$item.Offset) -ByReference ([bool]$Target.ByReference) -BorrowOrigin $Target.BorrowOrigin -BorrowOwner $Target.BorrowOwner -Left $Target -Symbol $Target.Symbol -Line $item.Line -Column $item.Column
  if(Test-StructType -Type $item.Type){
   if($item.Expression.Kind -eq 'StructLiteral'){Emit-StructInitialize -Target $fieldTarget -Literal $item.Expression}
   else{Emit-StructCopy -Destination $fieldTarget -Source $item.Expression -Type $item.Type}
  }else{
   $temp=Get-TempSlotPosition -Depth $script:TempDepth
   Emit-IntegerExpression -Node $item.Expression;Emit-StoreRaxFrame -SlotPosition $temp
   Emit-StoreRaxAtStructAddress -Target $fieldTarget -Type $item.Type -ValueTempPosition $temp
  }
 }
}
function Emit-StructReturn {
 param([object] $Source,[string] $Type)
 $layout=$script:StructTypes[$Type];$base=[int]$script:TempDepth
 Emit-StructAddress -Node $Source;Emit-StoreRaxFrame -SlotPosition (Get-TempSlotPosition -Depth $base);$script:TempDepth++
 Emit-LoadRaxFrame -SlotPosition 0x80;Emit-StoreRaxFrame -SlotPosition (Get-TempSlotPosition -Depth $script:TempDepth);$script:TempDepth++
 Emit-StructCopyPointers -Size ([int]$layout.Size) -DestinationTemp (Get-TempSlotPosition -Depth ($base+1)) -SourceTemp (Get-TempSlotPosition -Depth $base)
 Emit-LoadRaxFrame -SlotPosition (Get-TempSlotPosition -Depth ($base+1));$script:TempDepth=$base
}
function Emit-StructCallToDestination {
 param([object] $Node,[object] $Destination)
 if(-not (Test-StructType -Type $Node.Type)){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Expected a struct-returning internal function.'}
 $base=[int]$script:TempDepth
 Emit-StructAddress -Node $Destination;Emit-StoreRaxFrame -SlotPosition (Get-TempSlotPosition -Depth $base);$script:TempDepth++
 foreach($arg in $Node.Arguments){
  if(Test-StructType -Type $arg.Type){Emit-StructAddress -Node $arg}
  elseif(Test-DescriptorType -Type $arg.Type){Emit-DescriptorAddress -Node $arg}
  else{Emit-IntegerExpression -Node $arg}
  Emit-StoreRaxFrame -SlotPosition (Get-TempSlotPosition -Depth $script:TempDepth);$script:TempDepth++
 }
 $total=$Node.Arguments.Count+1
 if($total -gt 16){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Struct-returning calls support at most 15 explicit arguments.'}
 $stack=[Math]::Max(0,$total-4);$frame=Align-Up -Value (0x20+($stack*8)) -Alignment 0x10
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x81,0xEC));Emit-I32 -Value $frame
 for($i=0;$i -lt $total;$i++){
  Emit-LoadRaxFrame -SlotPosition (Get-TempSlotPosition -Depth ($base+$i))
  if($i -lt 4){switch($i){0{Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC1))}1{Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2))}2{Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC0))}3{Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC1))}}
  }else{Emit-StackArgumentRax -Offset (0x20+(($i-4)*8))}
 }
 Emit-CallFunction -Name $Node.Name;Emit-Bytes -Bytes ([byte[]]@(0x48,0x81,0xC4));Emit-I32 -Value $frame;$script:TempDepth=$base
}

function Emit-SliceReturn {
 param([object] $Source)
 $base=[int]$script:TempDepth
 $ptrSlot=Get-TempSlotPosition -Depth $base
 $lenSlot=Get-TempSlotPosition -Depth ($base+1)
 $script:TempDepth=$base+2
 Emit-DescriptorExpression -Node $Source
 Emit-StoreRaxFrame -SlotPosition $ptrSlot;Emit-StoreEdxFrame -SlotPosition $lenSlot
 Emit-LoadRaxFrame -SlotPosition 0x80
 Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC2))
 Emit-LoadRaxFrame -SlotPosition $ptrSlot
 Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0x02))
 Emit-LoadEaxFrame -SlotPosition $lenSlot
 Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0x42,0x08))
 Emit-LoadRaxFrame -SlotPosition 0x80
 $script:TempDepth=$base
}
function Emit-SliceCallToDestination {
 param([object] $Node,[object] $Destination)
 if(-not (Test-SliceType -Type $Node.Type)){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Expected a Slice<T>-returning internal function.'}
 if([string]::IsNullOrWhiteSpace([string]$Node.Name)){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Slice-return Call AST is missing callee name (kind={0}, builtin={1}, arguments={2})." -f $Node.Kind,$Node.Builtin,$Node.Arguments.Count)}
 $base=[int]$script:TempDepth
 Emit-DescriptorAddress -Node $Destination
 Emit-StoreRaxFrame -SlotPosition (Get-TempSlotPosition -Depth $base);$script:TempDepth++
 foreach($arg in $Node.Arguments){
  if(Test-StructType -Type $arg.Type){Emit-StructAddress -Node $arg}
  elseif(Test-DescriptorType -Type $arg.Type){Emit-DescriptorAddress -Node $arg}
  else{Emit-IntegerExpression -Node $arg}
  Emit-StoreRaxFrame -SlotPosition (Get-TempSlotPosition -Depth $script:TempDepth);$script:TempDepth++
 }
 $total=$Node.Arguments.Count+1
 if($total -gt 16){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Slice-returning calls support at most 15 explicit arguments.'}
 $stack=[Math]::Max(0,$total-4);$frame=Align-Up -Value (0x20+($stack*8)) -Alignment 0x10
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x81,0xEC));Emit-I32 -Value $frame
 for($i=0;$i -lt $total;$i++){
  Emit-LoadRaxFrame -SlotPosition (Get-TempSlotPosition -Depth ($base+$i))
  if($i -lt 4){switch($i){0{Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC1))}1{Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2))}2{Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC0))}3{Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC1))}}
  }else{Emit-StackArgumentRax -Offset (0x20+(($i-4)*8))}
 }
 Emit-CallFunction -Name $Node.Name
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x81,0xC4));Emit-I32 -Value $frame
 $script:TempDepth=$base
}
function Emit-IntegerExpression {
    param([object] $Node)
    $nodeInfo = Get-PrimitiveTypeInfo -Type ([string]$Node.Type)
    if($Node.Kind -eq 'AddressOf'){Emit-LValueAddress -Node $Node.Operand;return}
    if($Node.Kind -eq 'Dereference'){
        if(Test-StructType -Type $Node.Type){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'A dereferenced struct is an aggregate lvalue; use it as a struct value or select a field.'}
        Emit-LValueAddress -Node $Node
        Emit-LoadPrimitiveAtAddress -Type $Node.Type
        return
    }
    if($Node.Kind -eq 'Null'){Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0));return}
    if((Test-PointerType -Type $Node.Type) -and $Node.Kind -eq 'Variable'){Emit-LoadRaxFrame -SlotPosition (0x80+([int]$Node.Slot*16));return}
    if ($Node.Kind -eq 'Cast') { Emit-CastExpression -Node $Node; return }
    if ($Node.Kind -eq 'Comparison' -and (Get-PrimitiveTypeInfo -Type $Node.Left.Type).Size -eq 8) {
        $leftSlot = Get-TempSlotPosition -Depth $script:TempDepth
        Emit-IntegerExpression -Node $Node.Left
        Emit-StoreRaxFrame -SlotPosition $leftSlot
        $script:TempDepth++
        Emit-IntegerExpression -Node $Node.Right
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2))
        $script:TempDepth--
        Emit-LoadRaxFrame -SlotPosition $leftSlot
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xD0))
        $unsigned = -not (Get-PrimitiveTypeInfo -Type $Node.Left.Type).Signed
        switch ($Node.Operator) {
            '<'  { if ($unsigned) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x92,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x9C,0xC0)) } }
            '>'  { if ($unsigned) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x97,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x9F,0xC0)) } }
            '<=' { if ($unsigned) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x96,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x9E,0xC0)) } }
            '>=' { if ($unsigned) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x93,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x9D,0xC0)) } }
            '==' { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x94,0xC0)) }
            '!=' { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x95,0xC0)) }
            default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Unsupported comparison operator '{0}'." -f $Node.Operator) }
        }
        Emit-Bytes -Bytes ([byte[]]@(0x0F,0xB6,0xC0))
        return
    }
    if ($Node.Kind -eq 'Integer' -and $null -ne $nodeInfo -and $nodeInfo.Size -eq 8) {
        Emit-Bytes -Bytes ([byte[]]@(0x48,0xB8))
        if ($nodeInfo.Signed) {
            Emit-Bytes -Bytes ([BitConverter]::GetBytes([Int64]$Node.Value))
        } else {
            Emit-Bytes -Bytes ([BitConverter]::GetBytes([UInt64]$Node.Value))
        }
        return
    }
    if ($nodeInfo -and $nodeInfo.Size -eq 8 -and $Node.Kind -eq 'Variable') {
        Emit-LoadRaxFrame -SlotPosition (0x80 + ([int]$Node.Slot * 16))
        return
    }
    if ($nodeInfo -and $nodeInfo.Size -eq 8 -and $Node.Kind -eq 'Unary') {
        Emit-IntegerExpression -Node $Node.Operand
        if ($Node.Operator -eq '-') { Emit-Bytes -Bytes ([byte[]]@(0x48,0xF7,0xD8)) }
        return
    }
    if ($nodeInfo -and $nodeInfo.Size -eq 8 -and $Node.Kind -eq 'Binary') {
        $leftSlot = Get-TempSlotPosition -Depth $script:TempDepth
        Emit-IntegerExpression -Node $Node.Left
        Emit-StoreRaxFrame -SlotPosition $leftSlot
        $script:TempDepth++
        Emit-IntegerExpression -Node $Node.Right
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2)) # RDX = right
        $script:TempDepth--
        Emit-LoadRaxFrame -SlotPosition $leftSlot
        switch ($Node.Operator) {
            '+' { Emit-Bytes -Bytes ([byte[]]@(0x48,0x01,0xD0)) }
            '-' { Emit-Bytes -Bytes ([byte[]]@(0x48,0x29,0xD0)) }
            '*' { Emit-Bytes -Bytes ([byte[]]@(0x48,0x0F,0xAF,0xC2)) }
            '/' {
                Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xD1,0x48,0x85,0xC9))
                Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
                if ($nodeInfo.Signed) { Emit-Bytes -Bytes ([byte[]]@(0x48,0x99,0x48,0xF7,0xF9)) }
                else { Emit-Bytes -Bytes ([byte[]]@(0x31,0xD2,0x48,0xF7,0xF1)) }
            }
            default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Unsupported arithmetic operator '{0}'." -f $Node.Operator) }
        }
        return
    }
    if ($Node.Kind -eq 'Comparison' -and (Get-PrimitiveTypeInfo -Type $Node.Left.Type).Size -eq 8) {
        $leftSlot = Get-TempSlotPosition -Depth $script:TempDepth
        Emit-IntegerExpression -Node $Node.Left
        Emit-StoreRaxFrame -SlotPosition $leftSlot
        $script:TempDepth++
        Emit-IntegerExpression -Node $Node.Right
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2)) # RDX = right
        $script:TempDepth--
        Emit-LoadRaxFrame -SlotPosition $leftSlot
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xD0)) # CMP RAX,RDX
        $unsigned = -not (Get-PrimitiveTypeInfo -Type $Node.Left.Type).Signed
        switch ($Node.Operator) {
            '<'  { if ($unsigned) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x92,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x9C,0xC0)) } }
            '>'  { if ($unsigned) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x97,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x9F,0xC0)) } }
            '<=' { if ($unsigned) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x96,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x9E,0xC0)) } }
            '>=' { if ($unsigned) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x93,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x9D,0xC0)) } }
            '==' { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x94,0xC0)) }
            '!=' { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x95,0xC0)) }
            default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Unsupported comparison operator '{0}'." -f $Node.Operator) }
        }
        Emit-Bytes -Bytes ([byte[]]@(0x0F,0xB6,0xC0))
        return
    }
    switch ($Node.Kind) {
        'Index' { Emit-IndexExpression -Node $Node; return }
        'Length' {
            if ($Node.Operand.Type -eq 'String') { Emit-StringExpression -Node $Node.Operand }
            elseif (Test-DescriptorType -Type $Node.Operand.Type) { Emit-DescriptorExpression -Node $Node.Operand }
            else { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'len received an unsupported expression type.' }
            Emit-Bytes -Bytes ([byte[]]@(0x89,0xD0))
            return
        }
        'Integer' { Emit-Bytes -Bytes ([byte[]]@(0xB8)); Emit-I32 -Value ([long]$Node.Value); return }
        'Boolean' { Emit-Bytes -Bytes ([byte[]]@(0xB8)); Emit-I32 -Value ([int]([bool]$Node.Value)); return }
        'Variable' {
            if(Test-PointerType -Type $Node.Type){Emit-LoadRaxFrame -SlotPosition (0x80+([int]$Node.Slot*16));return}
            if (-not (Test-NumericType -Type $Node.Type) -and $Node.Type -ne 'Boolean') { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Internal type error: numeric primitive or Boolean expression expected.' }
            Emit-LoadEaxFrame -SlotPosition (0x80 + ([int]$Node.Slot * 16))
            return
        }
        'StructField' {if(Test-StructType -Type $Node.Type){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Nested struct field is an aggregate address; select a primitive leaf.'};Emit-StructFieldRead -Node $Node;return}
        'Unary' {
            Emit-IntegerExpression -Node $Node.Operand
            if ($Node.Operator -eq '-') {
                Emit-Bytes -Bytes ([byte[]]@(0xF7,0xD8))
                if ($Node.Type -eq 'Integer') { Emit-JumpConditional -ConditionCode 0x80 -Label '__runtime_fail' }
                Emit-NormalizePrimitiveEax -Type $Node.Type
            }
            return
        }
        'Not' {
            Emit-IntegerExpression -Node $Node.Operand
            Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0,0x0F,0x94,0xC0,0x0F,0xB6,0xC0))
            return
        }
        'Logical' {
            $trueLabel = New-UniqueLabel -Prefix 'logical_true'
            $falseLabel = New-UniqueLabel -Prefix 'logical_false'
            $doneLabel = New-UniqueLabel -Prefix 'logical_done'
            Emit-IntegerExpression -Node $Node.Left
            Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
            if ($Node.Operator -eq '&&') {
                Emit-JumpConditional -ConditionCode 0x84 -Label $falseLabel
                Emit-IntegerExpression -Node $Node.Right
                Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
                Emit-JumpConditional -ConditionCode 0x85 -Label $trueLabel
                Mark-CodeLabel -Label $falseLabel
                Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0))
                Emit-Jump -Label $doneLabel
                Mark-CodeLabel -Label $trueLabel
                Emit-Bytes -Bytes ([byte[]]@(0xB8,0x01,0x00,0x00,0x00))
            } elseif ($Node.Operator -eq '||') {
                Emit-JumpConditional -ConditionCode 0x85 -Label $trueLabel
                Emit-IntegerExpression -Node $Node.Right
                Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
                Emit-JumpConditional -ConditionCode 0x85 -Label $trueLabel
                Mark-CodeLabel -Label $falseLabel
                Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0))
                Emit-Jump -Label $doneLabel
                Mark-CodeLabel -Label $trueLabel
                Emit-Bytes -Bytes ([byte[]]@(0xB8,0x01,0x00,0x00,0x00))
            } else { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Unsupported logical operator '{0}'." -f $Node.Operator) }
            Mark-CodeLabel -Label $doneLabel
            return
        }
        'Comparison' {
            Emit-IntegerExpression -Node $Node.Left
            $tempSlot = Get-TempSlotPosition -Depth $script:TempDepth
            Emit-StoreEaxFrame -SlotPosition $tempSlot
            $script:TempDepth++
            Emit-IntegerExpression -Node $Node.Right
            $script:TempDepth--
            Emit-Bytes -Bytes ([byte[]]@(0x89,0xC1))
            Emit-LoadEaxFrame -SlotPosition $tempSlot
            Emit-Bytes -Bytes ([byte[]]@(0x39,0xC8))
            $comparisonInfo = Get-PrimitiveTypeInfo -Type $Node.Left.Type
            $unsignedComparison = ($null -ne $comparisonInfo -and -not $comparisonInfo.Signed)
            switch ($Node.Operator) {
                '<'  { if ($unsignedComparison) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x92,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x9C,0xC0)) } }
                '>'  { if ($unsignedComparison) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x97,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x9F,0xC0)) } }
                '<=' { if ($unsignedComparison) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x96,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x9E,0xC0)) } }
                '>=' { if ($unsignedComparison) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x93,0xC0)) } else { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x9D,0xC0)) } }
                '==' { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x94,0xC0)) }
                '!=' { Emit-Bytes -Bytes ([byte[]]@(0x0F,0x95,0xC0)) }
                default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Unsupported comparison operator '{0}'." -f $Node.Operator) }
            }
            Emit-Bytes -Bytes ([byte[]]@(0x0F,0xB6,0xC0))
            return
        }
        'Binary' {
            $binaryInfo = Get-PrimitiveTypeInfo -Type $Node.Type
            $tempSlot = Get-TempSlotPosition -Depth $script:TempDepth
            Emit-IntegerExpression -Node $Node.Left
            if ($null -ne $binaryInfo -and $binaryInfo.Size -eq 8) { Emit-StoreRaxFrame -SlotPosition $tempSlot } else { Emit-StoreEaxFrame -SlotPosition $tempSlot }
            $script:TempDepth++
            Emit-IntegerExpression -Node $Node.Right
            $script:TempDepth--
            if ($null -ne $binaryInfo -and $binaryInfo.Size -eq 8) {
                Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2))
                Emit-LoadRaxFrame -SlotPosition $tempSlot
                switch ($Node.Operator) {
                    '+' { Emit-Bytes -Bytes ([byte[]]@(0x48,0x01,0xD0)) }
                    '-' { Emit-Bytes -Bytes ([byte[]]@(0x48,0x29,0xD0)) }
                    '*' { Emit-Bytes -Bytes ([byte[]]@(0x48,0x0F,0xAF,0xC2)) }
                    '/' {
                        Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xD1,0x48,0x85,0xC9))
                        Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
                        if ($binaryInfo.Signed) { Emit-Bytes -Bytes ([byte[]]@(0x48,0x99,0x48,0xF7,0xF9)) }
                        else { Emit-Bytes -Bytes ([byte[]]@(0x31,0xD2,0x48,0xF7,0xF1)) }
                    }
                    default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Unsupported arithmetic operator '{0}'." -f $Node.Operator) }
                }
            } else {
                Emit-Bytes -Bytes ([byte[]]@(0x89,0xC1))
                Emit-LoadEaxFrame -SlotPosition $tempSlot
                switch ($Node.Operator) {
                    '+' { Emit-Bytes -Bytes ([byte[]]@(0x01,0xC8)); if ($Node.Type -eq 'Integer') { Emit-JumpConditional -ConditionCode 0x80 -Label '__runtime_fail' } }
                    '-' { Emit-Bytes -Bytes ([byte[]]@(0x29,0xC8)); if ($Node.Type -eq 'Integer') { Emit-JumpConditional -ConditionCode 0x80 -Label '__runtime_fail' } }
                    '*' { Emit-Bytes -Bytes ([byte[]]@(0x0F,0xAF,0xC1)); if ($Node.Type -eq 'Integer') { Emit-JumpConditional -ConditionCode 0x80 -Label '__runtime_fail' } }
                    '/' {
                        Emit-Bytes -Bytes ([byte[]]@(0x85,0xC9)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
                        Emit-Bytes -Bytes ([byte[]]@(0x3D,0x00,0x00,0x00,0x80))
                        $continueLabel = New-UniqueLabel -Prefix 'divide_continue'
                        Emit-JumpConditional -ConditionCode 0x85 -Label $continueLabel
                        Emit-Bytes -Bytes ([byte[]]@(0x83,0xF9,0xFF)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
                        Mark-CodeLabel -Label $continueLabel
                        Emit-Bytes -Bytes ([byte[]]@(0x99,0xF7,0xF9))
                    }
                    default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Unsupported arithmetic operator '{0}'." -f $Node.Operator) }
                }
                Emit-NormalizePrimitiveEax -Type $Node.Type
            }
            return
        }
        'Call' {
            if (-not [string]::IsNullOrEmpty([string]$Node.Builtin)) { Emit-BuiltinCall -Node $Node; return }
            if(Test-SliceType -Type $Node.Type){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Slice-returning calls must initialize a named Slice<T> destination.'}
            $baseDepth = [int]$script:TempDepth
            $argumentCount = [int]$Node.Arguments.Count
            if ($argumentCount -gt 16) { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message "Function calls support at most 16 primitive arguments under the current Windows x64 ABI subset." }
            for ($i = 0; $i -lt $argumentCount; $i++) {
                if(Test-StructType -Type $Node.Arguments[$i].Type){Emit-StructAddress -Node $Node.Arguments[$i];Emit-StoreRaxFrame -SlotPosition (Get-TempSlotPosition -Depth $script:TempDepth)}
                elseif(Test-DescriptorType -Type $Node.Arguments[$i].Type){Emit-DescriptorAddress -Node $Node.Arguments[$i];Emit-StoreRaxFrame -SlotPosition (Get-TempSlotPosition -Depth $script:TempDepth)}
                else{Emit-IntegerExpression -Node $Node.Arguments[$i];$argInfo=Get-PrimitiveTypeInfo -Type $Node.Arguments[$i].Type;if(($null -ne $argInfo -and $argInfo.Size -eq 8) -or (Test-PointerType -Type $Node.Arguments[$i].Type)){Emit-StoreRaxFrame -SlotPosition (Get-TempSlotPosition -Depth $script:TempDepth)}else{Emit-StoreEaxFrame -SlotPosition (Get-TempSlotPosition -Depth $script:TempDepth)}}
                $script:TempDepth++
            }
            $stackArgumentCount = [Math]::Max(0, $argumentCount - 4)
            $callFrameSize = Align-Up -Value (0x20 + ($stackArgumentCount * 8)) -Alignment 0x10
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x81,0xEC)); Emit-I32 -Value $callFrameSize
            for ($i = 0; $i -lt [Math]::Min(4, $argumentCount); $i++) {
                $argInfo = Get-PrimitiveTypeInfo -Type $Node.Arguments[$i].Type
                if ((Test-StructType -Type $Node.Arguments[$i].Type) -or (Test-PointerType -Type $Node.Arguments[$i].Type) -or (Test-DescriptorType -Type $Node.Arguments[$i].Type) -or ($null -ne $argInfo -and $argInfo.Size -eq 8)) {
                    Emit-LoadRaxFrame -SlotPosition (Get-TempSlotPosition -Depth ($baseDepth + $i))
                    switch ($i) {
                        0 { Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC1)) }
                        1 { Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2)) }
                        2 { Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC0)) }
                        3 { Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC1)) }
                    }
                } else {
                    Emit-LoadEaxFrame -SlotPosition (Get-TempSlotPosition -Depth ($baseDepth + $i))
                    switch ($i) {
                        0 { Emit-Bytes -Bytes ([byte[]]@(0x89,0xC1)) }
                        1 { Emit-Bytes -Bytes ([byte[]]@(0x89,0xC2)) }
                        2 { Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC0)) }
                        3 { Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC1)) }
                    }
                }
            }
            for ($i = 4; $i -lt $argumentCount; $i++) {
                $argInfo = Get-PrimitiveTypeInfo -Type $Node.Arguments[$i].Type
                if ((Test-StructType -Type $Node.Arguments[$i].Type) -or (Test-PointerType -Type $Node.Arguments[$i].Type) -or (Test-DescriptorType -Type $Node.Arguments[$i].Type) -or ($null -ne $argInfo -and $argInfo.Size -eq 8)) { Emit-LoadRaxFrame -SlotPosition (Get-TempSlotPosition -Depth ($baseDepth + $i)) }
                else { Emit-LoadEaxFrame -SlotPosition (Get-TempSlotPosition -Depth ($baseDepth + $i)) }
                Emit-StackArgumentRax -Offset (0x20 + (($i - 4) * 8))
            }
            Emit-CallFunction -Name $Node.Name
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x81,0xC4)); Emit-I32 -Value $callFrameSize
            $script:TempDepth -= $argumentCount
            return
        }
        default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Internal code-generation error: unsupported numeric expression node '{0}'." -f $Node.Kind) }
    }
}
function Emit-StringExpression {
    param([object] $Node)
    switch ($Node.Kind) {
        'Call' {
            if ($Node.Type -ne 'String' -or [string]::IsNullOrEmpty([string]$Node.Builtin)) {
                Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Only native helpers returning String may be used as a string expression.'
            }
            Emit-BuiltinCall -Node $Node
            return
        }
        'String' {
            $item = Register-DataConstant -Value ([string]$Node.Value)
            Emit-DataAddress -DataItem $item
            Emit-Bytes -Bytes ([byte[]]@(0xBA))
            Emit-I32 -Value ([System.Text.Encoding]::ASCII.GetByteCount([string]$Node.Value))
            return
        }
        'Variable' {
            if ($Node.Type -ne 'String') { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Internal type error: string expression expected.' }
            $slotPosition = 0x80 + ([int]$Node.Slot * 16)
            Emit-LoadRaxFrame -SlotPosition $slotPosition
            Emit-LoadEdxFrame -SlotPosition ($slotPosition + 8)
            return
        }
        'Concat' {
            $baseDepth=[int]$script:TempDepth
            $leftPtr=Get-TempSlotPosition -Depth $baseDepth
            $leftLen=Get-TempSlotPosition -Depth ($baseDepth+1)
            $rightPtr=Get-TempSlotPosition -Depth ($baseDepth+2)
            $rightLen=Get-TempSlotPosition -Depth ($baseDepth+3)
            $totalLen=Get-TempSlotPosition -Depth ($baseDepth+4)
            $sizeSlot=Get-TempSlotPosition -Depth ($baseDepth+5)
            $destSlot=Get-TempSlotPosition -Depth ($baseDepth+6)
            $script:TempDepth=$baseDepth+7
            Emit-StringExpression -Node $Node.Left
            Emit-StoreRaxFrame -SlotPosition $leftPtr
            Emit-StoreEdxFrame -SlotPosition $leftLen
            Emit-StringExpression -Node $Node.Right
            Emit-StoreRaxFrame -SlotPosition $rightPtr
            Emit-StoreEdxFrame -SlotPosition $rightLen
            Emit-LoadEaxFrame -SlotPosition $leftLen
            Emit-Bytes -Bytes ([byte[]]@(0x03,0x85))
            Emit-I32 -Value (Get-FrameDisp -SlotPosition $rightLen)
            Emit-JumpConditional -ConditionCode 0x80 -Label '__runtime_fail'
            Emit-StoreEaxFrame -SlotPosition $totalLen
            Emit-Bytes -Bytes ([byte[]]@(0x83,0xC0,0x01))
            Emit-JumpConditional -ConditionCode 0x82 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x89,0xC0))
            Emit-StoreRaxFrame -SlotPosition $sizeSlot
            Emit-HeapBufferAllocation -ByteCountSlot $sizeSlot
            Emit-StoreRaxFrame -SlotPosition $destSlot
            Emit-LoadRcxFrame -SlotPosition $destSlot
            Emit-LoadRdxFrame -SlotPosition $leftPtr
            Emit-LoadEaxFrame -SlotPosition $leftLen
            Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC0))
            Emit-Win64CallIat -TargetRva ([UInt32]0x3198)
            Emit-LoadRaxFrame -SlotPosition $destSlot
            Emit-LoadEdxFrame -SlotPosition $leftLen
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xD2,0x48,0x01,0xC2,0x48,0x89,0xD1))
            Emit-LoadRdxFrame -SlotPosition $rightPtr
            Emit-LoadEaxFrame -SlotPosition $rightLen
            Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC0))
            Emit-Win64CallIat -TargetRva ([UInt32]0x3198)
            Emit-LoadRaxFrame -SlotPosition $destSlot
            Emit-LoadEdxFrame -SlotPosition $totalLen
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xD2,0x48,0x01,0xD0,0xC6,0x00,0x00))
            Emit-LoadRaxFrame -SlotPosition $destSlot
            Emit-LoadEdxFrame -SlotPosition $totalLen
            $script:TempDepth=$baseDepth
            return
        }
        'Substring' {
            $baseDepth=[int]$script:TempDepth
            $srcPtr=Get-TempSlotPosition -Depth $baseDepth
            $srcLen=Get-TempSlotPosition -Depth ($baseDepth+1)
            $startSlot=Get-TempSlotPosition -Depth ($baseDepth+2)
            $countSlot=Get-TempSlotPosition -Depth ($baseDepth+3)
            $sizeSlot=Get-TempSlotPosition -Depth ($baseDepth+4)
            $destSlot=Get-TempSlotPosition -Depth ($baseDepth+5)
            $script:TempDepth=$baseDepth+6
            Emit-StringExpression -Node $Node.Arguments[0]
            Emit-StoreRaxFrame -SlotPosition $srcPtr
            Emit-StoreEdxFrame -SlotPosition $srcLen
            Emit-IntegerExpression -Node $Node.Arguments[1]
            $startInfo=Get-PrimitiveTypeInfo -Type $Node.Arguments[1].Type
            if($startInfo.Signed){Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0));Emit-JumpConditional -ConditionCode 0x88 -Label '__runtime_fail'}
            Emit-StoreEaxFrame -SlotPosition $startSlot
            Emit-IntegerExpression -Node $Node.Arguments[2]
            $countInfo=Get-PrimitiveTypeInfo -Type $Node.Arguments[2].Type
            if($countInfo.Signed){Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0));Emit-JumpConditional -ConditionCode 0x88 -Label '__runtime_fail'}
            Emit-StoreEaxFrame -SlotPosition $countSlot
            Emit-LoadEaxFrame -SlotPosition $startSlot
            Emit-Bytes -Bytes ([byte[]]@(0x03,0x85))
            Emit-I32 -Value (Get-FrameDisp -SlotPosition $countSlot)
            Emit-JumpConditional -ConditionCode 0x80 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x3B,0x85))
            Emit-I32 -Value (Get-FrameDisp -SlotPosition $srcLen)
            Emit-JumpConditional -ConditionCode 0x87 -Label '__runtime_fail'
            Emit-LoadEaxFrame -SlotPosition $countSlot
            Emit-Bytes -Bytes ([byte[]]@(0x83,0xC0,0x01))
            Emit-JumpConditional -ConditionCode 0x82 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x89,0xC0))
            Emit-StoreRaxFrame -SlotPosition $sizeSlot
            Emit-HeapBufferAllocation -ByteCountSlot $sizeSlot
            Emit-StoreRaxFrame -SlotPosition $destSlot
            Emit-LoadRaxFrame -SlotPosition $srcPtr
            Emit-LoadEdxFrame -SlotPosition $startSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xD2,0x48,0x01,0xC2,0x48,0x89,0xD2))
            Emit-LoadRcxFrame -SlotPosition $destSlot
            Emit-LoadEaxFrame -SlotPosition $countSlot
            Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC0))
            Emit-Win64CallIat -TargetRva ([UInt32]0x3198)
            Emit-LoadRaxFrame -SlotPosition $destSlot
            Emit-LoadEdxFrame -SlotPosition $countSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xD2,0x48,0x01,0xD0,0xC6,0x00,0x00))
            Emit-LoadRaxFrame -SlotPosition $destSlot
            Emit-LoadEdxFrame -SlotPosition $countSlot
            $script:TempDepth=$baseDepth
            return
        }
        default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Internal code-generation error: unsupported string expression node.' }
    }
}
function Emit-WriteCall {
    Emit-LoadRcxFrame -SlotPosition 0x78; Emit-LeaR9Frame -SlotPosition 0x70
    Emit-Win64CallIat -TargetRva ([UInt32]0x3078) -StackArguments @(
        @{ Kind = 'Immediate'; Value = 0 }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
}
function Emit-PrintString {
    param([object] $Node)
    Emit-StringExpression -Node $Node; Emit-Bytes -Bytes ([byte[]]@(0x41, 0x89, 0xD0)); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC2)); Emit-WriteCall
    $newlineItem = Register-DataConstant -Value "`r`n"; Emit-DataAddress -DataItem $newlineItem; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC2)); Emit-Bytes -Bytes ([byte[]]@(0x41, 0xB8, 0x02, 0x00, 0x00, 0x00)); Emit-WriteCall
}
function Emit-PrintInteger {
    param([object] $Node)
    $info = Get-PrimitiveTypeInfo -Type $Node.Type
    if ($null -eq $info) { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'print expects a numeric primitive or Boolean value.' }
    Emit-IntegerExpression -Node $Node
    $isSigned64 = ($info.Size -eq 8 -and $info.Signed)
    if ($isSigned64) {
        # wsprintfA's signed I64 format path is not consistently implemented across
        # Windows versions. Convert a signed value to its unsigned magnitude and
        # prepend the sign ourselves, including the Int64.MinValue bit pattern.
        $positiveLabel = New-UniqueLabel -Prefix 'print_i64_positive'
        $magnitudeReady = New-UniqueLabel -Prefix 'print_i64_magnitude'
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0)) # test rax,rax
        Emit-JumpConditional -ConditionCode 0x89 -Label $positiveLabel # jns
        Emit-Bytes -Bytes ([byte[]]@(0xC7,0x85))
        Emit-I32 -Value (Get-FrameDisp -SlotPosition 0x68)
        Emit-I32 -Value 1 # sign flag; preserve RAX before negation
        Emit-Bytes -Bytes ([byte[]]@(0x48,0xF7,0xD8)) # neg rax; Int64.MinValue remains unsigned magnitude 0x8000...
        Emit-Jump -Label $magnitudeReady
        Mark-CodeLabel -Label $positiveLabel
        Emit-Bytes -Bytes ([byte[]]@(0xC7,0x85))
        Emit-I32 -Value (Get-FrameDisp -SlotPosition 0x68)
        Emit-I32 -Value 0 # sign flag; preserve positive RAX
        Mark-CodeLabel -Label $magnitudeReady
        Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC0)) # R8 = magnitude
        $formatItem = Register-DataConstant -Value '%I64u'
        Emit-LeaRcxFrame -SlotPosition 0x30
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC1,0x01)) # write digits at buffer + 1
        Emit-DataAddress -DataItem $formatItem
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2))
        Emit-CallIat -TargetRva ([UInt32]0x3090)
        Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
        Emit-JumpConditional -ConditionCode 0x8E -Label '__runtime_fail'
        Emit-StoreEaxFrame -SlotPosition 0x74
        $noSignLabel = New-UniqueLabel -Prefix 'print_i64_no_sign'
        Emit-LoadEaxFrame -SlotPosition 0x68
        Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
        Emit-JumpConditional -ConditionCode 0x84 -Label $noSignLabel
        Emit-LeaRaxFrame -SlotPosition 0x30
        Emit-Bytes -Bytes ([byte[]]@(0xC6,0x00,0x2D)) # buffer[0] = '-'
        Emit-StoreRaxFrame -SlotPosition 0x60
        Emit-LoadEaxFrame -SlotPosition 0x74
        Emit-Bytes -Bytes ([byte[]]@(0xFF,0xC0))
        Emit-StoreEaxFrame -SlotPosition 0x74
        $signedDoneLabel = New-UniqueLabel -Prefix 'print_i64_sign_done'
        Emit-Jump -Label $signedDoneLabel
        Mark-CodeLabel -Label $noSignLabel
        Emit-LeaRaxFrame -SlotPosition 0x30
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC0,0x01))
        Emit-StoreRaxFrame -SlotPosition 0x60
        Mark-CodeLabel -Label $signedDoneLabel
    } else {
        if ($info.Size -eq 8) {
            $formatText = '%I64u'
            Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC0)) # R8 = RAX
        } else {
            $formatText = if ($info.Boolean -or $info.Signed) { '%d' } else { '%u' }
            Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC0)) # R8D = EAX
        }
        $formatItem = Register-DataConstant -Value $formatText
        Emit-LeaRcxFrame -SlotPosition 0x30
        Emit-DataAddress -DataItem $formatItem
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2))
        Emit-CallIat -TargetRva ([UInt32]0x3090)
        Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
        Emit-JumpConditional -ConditionCode 0x8E -Label '__runtime_fail'
        Emit-StoreEaxFrame -SlotPosition 0x74
        Emit-LeaRaxFrame -SlotPosition 0x30
        Emit-StoreRaxFrame -SlotPosition 0x60
    }
    # Append CR/LF to the rendered byte sequence and write exactly length + 2 bytes.
    Emit-LoadRaxFrame -SlotPosition 0x60
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2))
    Emit-LoadEaxFrame -SlotPosition 0x74
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xC0,0x48,0x01,0xC2))
    Emit-Bytes -Bytes ([byte[]]@(0xC6,0x02,0x0D,0xC6,0x42,0x01,0x0A))
    Emit-LoadRcxFrame -SlotPosition 0x78
    Emit-LoadRdxFrame -SlotPosition 0x60
    Emit-LoadEaxFrame -SlotPosition 0x74
    Emit-Bytes -Bytes ([byte[]]@(0x83,0xC0,0x02,0x41,0x89,0xC0))
    Emit-LeaR9Frame -SlotPosition 0x70
    Emit-Win64CallIat -TargetRva ([UInt32]0x3078) -StackArguments @(
        @{ Kind = 'Immediate'; Value = 0 }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
}
function Emit-Statement {
    param([object] $Statement)
    switch ($Statement.Kind) {
        'Let' {
            $slot = 0x80 + ([int]$Statement.Slot * 16)
            $destination=New-AstNode -Kind 'Variable' -Type $Statement.Type -Name $Statement.Name -Slot $Statement.Slot -ByReference $false -Line $Statement.Line -Column $Statement.Column
            if(Test-StructType -Type $Statement.Type){
                if($Statement.Expression.Kind -eq 'StructLiteral'){Emit-StructInitialize -Target $destination -Literal $Statement.Expression}
                elseif($Statement.Expression.Kind -eq 'Call' -and (Test-StructType -Type $Statement.Expression.Type)){Emit-StructCallToDestination -Node $Statement.Expression -Destination $destination}
                elseif(Test-StructLValue -Node $Statement.Expression){Emit-StructCopy -Destination $destination -Source $Statement.Expression -Type $Statement.Type}
                else{Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message 'Invalid struct initializer.'}
                return
            }
            if((Test-SliceType -Type $Statement.Type) -and $Statement.Expression.Kind -eq 'Call'){
                Emit-SliceCallToDestination -Node $Statement.Expression -Destination $destination
                return
            }
            if(Test-DescriptorType -Type $Statement.Type){
                Emit-DescriptorExpression -Node $Statement.Expression
                Emit-StoreRaxFrame -SlotPosition $slot
                Emit-StoreEdxFrame -SlotPosition ($slot+8)
                return
            }
            if(Test-PointerType -Type $Statement.Type){
                Emit-IntegerExpression -Node $Statement.Expression
                Emit-StoreRaxFrame -SlotPosition $slot
                return
            }
            if ((Test-NumericType -Type $Statement.Type) -or $Statement.Type -eq 'Boolean') {
                Emit-IntegerExpression -Node $Statement.Expression
                $info = Get-PrimitiveTypeInfo -Type $Statement.Type
                if ($info.Size -eq 8) { Emit-StoreRaxFrame -SlotPosition $slot } else { Emit-StoreEaxFrame -SlotPosition $slot }
            } else {
                Emit-StringExpression -Node $Statement.Expression
                Emit-StoreRaxFrame -SlotPosition $slot
                Emit-StoreEdxFrame -SlotPosition ($slot + 8)
            }
            return
        }
        'LValueAssign' {
            $target=$Statement.Target
            if(Test-StructType -Type $Statement.Type){
                if($Statement.Expression.Kind -eq 'StructLiteral'){Emit-StructInitialize -Target $target -Literal $Statement.Expression}
                elseif($Statement.Expression.Kind -eq 'Call' -and (Test-StructType -Type $Statement.Expression.Type)){Emit-StructCallToDestination -Node $Statement.Expression -Destination $target}
                else{Emit-StructCopy -Destination $target -Source $Statement.Expression -Type $Statement.Type}
            }else{
                $valueSlot=Get-TempSlotPosition -Depth $script:TempDepth
                Emit-IntegerExpression -Node $Statement.Expression
                Emit-StoreRaxFrame -SlotPosition $valueSlot
                Emit-LValueAddress -Node $target
                Emit-StorePrimitiveAtAddress -Type $Statement.Type -ValueSlot $valueSlot
            }
            return
        }
        'IndexAssign' { Emit-ArrayIndexAssignment -Statement $Statement; return }
        'StructFieldAssign' {$target=$Statement.IndexExpression;if(Test-StructType -Type $Statement.Type){if($Statement.Expression.Kind -eq 'StructLiteral'){Emit-StructInitialize -Target $target -Literal $Statement.Expression}elseif($Statement.Expression.Kind -eq 'Call' -and (Test-StructType -Type $Statement.Expression.Type)){Emit-StructCallToDestination -Node $Statement.Expression -Destination $target}else{Emit-StructCopy -Destination $target -Source $Statement.Expression -Type $Statement.Type}}else{$temp=Get-TempSlotPosition -Depth $script:TempDepth;Emit-IntegerExpression -Node $Statement.Expression;Emit-StoreRaxFrame -SlotPosition $temp;Emit-StoreRaxAtStructAddress -Target $target -Type $Statement.Type -ValueTempPosition $temp};return}
        'Assign' {
            $slot = 0x80 + ([int]$Statement.Slot * 16)
            $destination=New-AstNode -Kind 'Variable' -Type $Statement.Type -Name $Statement.Name -Slot $Statement.Slot -ByReference $false -Line $Statement.Line -Column $Statement.Column
            if(Test-StructType -Type $Statement.Type){
                if($Statement.Expression.Kind -eq 'StructLiteral'){Emit-StructInitialize -Target $destination -Literal $Statement.Expression}
                elseif($Statement.Expression.Kind -eq 'Call' -and (Test-StructType -Type $Statement.Expression.Type)){Emit-StructCallToDestination -Node $Statement.Expression -Destination $destination}
                else{Emit-StructCopy -Destination $destination -Source $Statement.Expression -Type $Statement.Type}
                return
            }
            if((Test-SliceType -Type $Statement.Type) -and $Statement.Expression.Kind -eq 'Call'){
                Emit-SliceCallToDestination -Node $Statement.Expression -Destination $destination
                return
            }
            if(Test-DescriptorType -Type $Statement.Type){
                Emit-DescriptorExpression -Node $Statement.Expression
                Emit-StoreRaxFrame -SlotPosition $slot
                Emit-StoreEdxFrame -SlotPosition ($slot+8)
                return
            }
            if(Test-PointerType -Type $Statement.Type){
                Emit-IntegerExpression -Node $Statement.Expression
                Emit-StoreRaxFrame -SlotPosition $slot
                return
            }
            if ((Test-NumericType -Type $Statement.Type) -or $Statement.Type -eq 'Boolean') {
                Emit-IntegerExpression -Node $Statement.Expression
                $info = Get-PrimitiveTypeInfo -Type $Statement.Type
                if ($info.Size -eq 8) { Emit-StoreRaxFrame -SlotPosition $slot } else { Emit-StoreEaxFrame -SlotPosition $slot }
            } else {
                Emit-StringExpression -Node $Statement.Expression
                Emit-StoreRaxFrame -SlotPosition $slot
                Emit-StoreEdxFrame -SlotPosition ($slot + 8)
            }
            return
        }
        'Print' { if ($Statement.Expression.Type -eq 'String') { Emit-PrintString -Node $Statement.Expression } else { Emit-PrintInteger -Node $Statement.Expression }; return }
        'Return' {
            if(Test-StructType -Type $Statement.Expression.Type){Emit-StructReturn -Source $Statement.Expression -Type $Statement.Expression.Type}
            elseif(Test-SliceType -Type $Statement.Expression.Type){Emit-SliceReturn -Source $Statement.Expression}
            else{Emit-IntegerExpression -Node $Statement.Expression}
            if ([string]::IsNullOrEmpty([string]$script:ActiveFunctionEpilogueLabel)) { throw 'Internal code-generation error: nested return has no active function epilogue.' }
            Emit-Jump -Label $script:ActiveFunctionEpilogueLabel
            return
        }
        'Break' {
            if ($script:EmitLoopStack.Count -le 0) { throw 'Internal code-generation error: break has no active loop target.' }
            Emit-Jump -Label $script:EmitLoopStack[$script:EmitLoopStack.Count - 1].Done
            return
        }
        'Continue' {
            if ($script:EmitLoopStack.Count -le 0) { throw 'Internal code-generation error: continue has no active loop target.' }
            Emit-Jump -Label $script:EmitLoopStack[$script:EmitLoopStack.Count - 1].Start
            return
        }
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
            $loopStart = New-UniqueLabel -Prefix 'while_condition'
            $loopDone = New-UniqueLabel -Prefix 'while_exit'
            Mark-CodeLabel -Label $loopStart
            Emit-IntegerExpression -Node $Statement.Expression
            Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0))
            Emit-JumpConditional -ConditionCode 0x84 -Label $loopDone
            $script:EmitLoopStack.Add([pscustomobject]@{ Start = $loopStart; Done = $loopDone })
            try { foreach ($child in $Statement.Statements) { Emit-Statement -Statement $child } }
            finally { $script:EmitLoopStack.RemoveAt($script:EmitLoopStack.Count - 1) }
            Emit-Jump -Label $loopStart
            Mark-CodeLabel -Label $loopDone
            return
        }
        default { Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message ("Unsupported statement kind '{0}'." -f $Statement.Kind) }
    }
}
function Set-FrameSize {
    param([object] $Context, [int] $NodeCount)
    $Context.TempSlots = [Math]::Max(8, ($NodeCount + 8))
    $Context.ScratchPosition = [int](0x80 + ([int]$Context.SlotCount * 16) + ([int]$Context.TempSlots * 16))
    $required = [int]($Context.ScratchPosition + 0x1010)
    $Context.FrameSize = Align-Up -Value $required -Alignment 0x10
    if ($Context.FrameSize -gt 0x100000) { throw "Function or main frame is too large: $($Context.FrameSize) bytes." }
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
    $prologueStart = $script:Code.Count
    Emit-Bytes -Bytes ([byte[]]@(0x55, 0x48, 0x89, 0xE5)) # push rbp; mov rbp,rsp
    Emit-StackProbe -FrameSize ([int]$Context.FrameSize)
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x81, 0xEC)); Emit-I32 -Value $Context.FrameSize # sub rsp,imm32
    $Context.PrologueSize = [int]($script:Code.Count - $prologueStart)
    $Context.StackAllocCodeOffset = $Context.PrologueSize
    if ($Context.PrologueSize -gt 255) { throw "Generated unwind prologue exceeds 255 bytes: $($Context.PrologueSize)." }
    if ($null -ne $Function) {
        if ($Function.Parameters.Count -gt 16) {
            throw "Function '$($Function.Name)' exceeds the supported Windows x64 integer-argument limit of 16."
        }

        $abiShift=if((Test-StructType -Type $Function.ReturnType) -or (Test-SliceType -Type $Function.ReturnType)){1}else{0}
        if($abiShift -eq 1){Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0x8D));Emit-I32 -Value (Get-FrameDisp -SlotPosition 0x80)}
        for($i=0;$i -lt $Function.Parameters.Count;$i++){
            $abiIndex=$i+$abiShift
            $slotPosition=0x80+(($i+$abiShift)*16)
            $parameterType=[string]$Function.Parameters[$i].Type
            $parameterInfo=Get-PrimitiveTypeInfo -Type $parameterType
            $isQword=($null -ne $parameterInfo -and $parameterInfo.Size -eq 8) -or (Test-StructType -Type $parameterType) -or (Test-PointerType -Type $parameterType) -or (Test-DescriptorType -Type $parameterType)
            if($abiIndex -lt 4){
                if($isQword){
                    switch($abiIndex){
                        0 {Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0x8D));Emit-I32 -Value (Get-FrameDisp -SlotPosition $slotPosition)}
                        1 {Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0x95));Emit-I32 -Value (Get-FrameDisp -SlotPosition $slotPosition)}
                        2 {Emit-Bytes -Bytes ([byte[]]@(0x4C,0x89,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition $slotPosition)}
                        3 {Emit-Bytes -Bytes ([byte[]]@(0x4C,0x89,0x8D));Emit-I32 -Value (Get-FrameDisp -SlotPosition $slotPosition)}
                    }
                }else{
                    switch($abiIndex){
                        0 {Emit-StoreEcxFrame -SlotPosition $slotPosition}
                        1 {Emit-StoreEdxFrame -SlotPosition $slotPosition}
                        2 {Emit-StoreR8dFrame -SlotPosition $slotPosition}
                        3 {Emit-StoreR9dFrame -SlotPosition $slotPosition}
                    }
                }
            }else{
                $incomingOffset=0x30+(($abiIndex-4)*8)
                if($isQword){Emit-Bytes -Bytes ([byte[]]@(0x48,0x8B,0x85));Emit-I32 -Value $incomingOffset;Emit-StoreRaxFrame -SlotPosition $slotPosition}
                else{Emit-Bytes -Bytes ([byte[]]@(0x8B,0x85));Emit-I32 -Value $incomingOffset;Emit-StoreEaxFrame -SlotPosition $slotPosition}
            }
        }
    }
    Emit-Bytes -Bytes ([byte[]]@(0xB9, 0xF5, 0xFF, 0xFF, 0xFF, 0x48, 0x83, 0xEC, 0x20)); Emit-CallIat -TargetRva ([UInt32]0x3070); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x20))
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xF8, 0xFF)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
    Emit-StoreRaxFrame -SlotPosition 0x78
}
function New-UnwindInfoBytes {
    param([object] $Context)
    $frameSize = [int]$Context.FrameSize
    if ($frameSize -lt 0x1000 -or ($frameSize % 16) -ne 0) { throw "Unwind metadata received an invalid frame size: $frameSize." }
    $allocInfo = if ($frameSize -le 0x7FFF8) { 0 } else { 1 }
    $countOfCodes = if ($allocInfo -eq 0) { 4 } else { 5 }
    $bytes = [System.Collections.Generic.List[byte]]::new()
    $bytes.Add([byte]1) # version 1, flags 0
    $bytes.Add([byte]$Context.PrologueSize)
    $bytes.Add([byte]$countOfCodes)
    $bytes.Add([byte]0x05) # frame register RBP, frame offset 0
    $bytes.Add([byte]$Context.StackAllocCodeOffset)
    $bytes.Add([byte](($allocInfo -shl 4) -bor 0x01)) # UWOP_ALLOC_LARGE
    if ($allocInfo -eq 0) {
        $scaledSize = [UInt16]($frameSize / 8)
        $bytes.AddRange([BitConverter]::GetBytes($scaledSize))
    } else {
        $bytes.AddRange([BitConverter]::GetBytes([UInt32]$frameSize))
    }
    $bytes.Add([byte]4); $bytes.Add([byte]0x03) # UWOP_SET_FPREG
    $bytes.Add([byte]1); $bytes.Add([byte]0x50) # UWOP_PUSH_NONVOL RBP
    if (($countOfCodes % 2) -ne 0) { $bytes.Add([byte]0); $bytes.Add([byte]0) }
    return ,$bytes.ToArray()
}
function Emit-Epilogue { Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8D, 0x65, 0x00, 0x5D, 0xC3)) } # lea rsp,[rbp+0]; pop rbp; ret (legal x64 epilogue)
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



function Get-IRSlotPosition {
 param([object]$Value)
 if($null -eq $Value){throw 'IR selector received a null virtual-register value.'}
 $idProperty=$Value.PSObject.Properties['Id']
 if($null -ne $idProperty){$id=[string]$idProperty.Value}
 else{
  $resultProperty=$Value.PSObject.Properties['Result']
  if($null -eq $resultProperty -or $null -eq $resultProperty.Value){throw 'IR selector slot lookup requires a value Id or an instruction Result.'}
  $id=[string]$resultProperty.Value
 }
 if(-not $script:IRCurrentRegisterSlots.ContainsKey($id)){throw "IR selector has no spill/local slot for $id."}
 return [int]$script:IRCurrentRegisterSlots[$id].SlotPosition
}
function Get-IRDefinition {
 param([object]$Value)
 $id=[string]$Value.Id
 if(-not $script:IRCurrentDefinitions.ContainsKey($id)){throw "IR selector has no definition for $id."}
 return $script:IRCurrentDefinitions[$id]
}
function Get-IRLocalSlot {
 param([int]$Slot)
 $key=[string]$Slot
 if(-not $script:IRCurrentLocalSlots.ContainsKey($key)){throw "IR selector has no local slot $Slot in $($script:IRCurrentFunction.Name)."}
 return $script:IRCurrentLocalSlots[$key]
}
function Get-IRTypeSize {
 param([string]$Type)
 $info=Get-LanguageTypeInfo -Type $Type
 if($null -eq $info){throw "IR selector does not support type '$Type'."}
 return [int]$info.Size
}
function Test-IRFatValueType {
 param([string]$Type)
 return ($Type -ceq 'String' -or (Test-DescriptorType -Type $Type))
}
function Emit-IRLoadValueRax {
 param([object]$Value)
 $definition=Get-IRDefinition -Value $Value
 # Alloca produces an address-valued Ptr<T>, not the bytes stored at that local.
 # Reusing the address selector is essential for &local, typed pointer call
 # arguments, and Ptr<Struct> field access; loading the slot contents here
 # would turn a stack address into an arbitrary pointer value.
 if([string]$definition.Op -ceq 'Alloca'){
  Emit-IRAddressRax -Value $Value
  return
 }
 $slot=Get-IRSlotPosition -Value $Value
 $type=[string]$Value.Type
 if(Test-StructType -Type $type){Emit-LeaRaxFrame -SlotPosition $slot}
 else{Emit-LoadRaxFrame -SlotPosition $slot;$primitive=Get-PrimitiveTypeInfo -Type $type;if($null -ne $primitive -and -not [bool]$primitive.Boolean -and [int]$primitive.Size -lt 8){Emit-NormalizePrimitiveEax -Type $type;Emit-ExtendPrimitiveToRax -Type $type}}
}
function Emit-IRLoadDescriptor {
 param([object]$Value)
 $slot=Get-IRSlotPosition -Value $Value
 Emit-LoadRaxFrame -SlotPosition $slot
 Emit-LoadEdxFrame -SlotPosition ($slot+8)
}
function Emit-IRSaveResult {
 param([object]$Instruction)
 $slot=Get-IRSlotPosition -Value $Instruction
 if(Test-IRFatValueType -Type ([string]$Instruction.Type)){
  Emit-StoreRaxFrame -SlotPosition $slot
  Emit-StoreEdxFrame -SlotPosition ($slot+8)
 }else{
  Emit-StoreRaxFrame -SlotPosition $slot
 }
}
function Emit-IRAddressRax {
 param([object]$Value)
 $definition=Get-IRDefinition -Value $Value
 if([string]$definition.Op -ceq 'Alloca'){
  $local=Get-IRLocalSlot -Slot ([int]$definition.Metadata.Slot)
  if([string]$local.StorageMode -ceq 'IndirectParameter'){Emit-LoadRaxFrame -SlotPosition ([int]$local.SlotPosition)}
  else{Emit-LeaRaxFrame -SlotPosition ([int]$local.SlotPosition)}
  return
 }
 Emit-IRLoadValueRax -Value $Value
}
function Emit-IRCopyMemory {
 param([int]$DestinationTemp,[int]$SourceTemp,[int]$Size)
 if($Size -le 0){throw "IR memory copy size must be positive: $Size."}
 Emit-LoadRcxFrame -SlotPosition $DestinationTemp
 Emit-LoadRdxFrame -SlotPosition $SourceTemp
 Emit-Bytes -Bytes ([byte[]]@(0x41,0xB8));Emit-I32 -Value $Size
 Emit-Win64CallIat -TargetRva ([UInt32]0x3198)
}
function Emit-IRCopyValueToAddress {
 param([object]$Value,[int]$DestinationTemp)
 $type=[string]$Value.Type
 if(Test-StructType -Type $type){
  $sourceTemp=Get-TempSlotPosition -Depth $script:TempDepth
  $script:TempDepth++
  Emit-LeaRaxFrame -SlotPosition (Get-IRSlotPosition -Value $Value)
  Emit-StoreRaxFrame -SlotPosition $sourceTemp
  Emit-IRCopyMemory -DestinationTemp $DestinationTemp -SourceTemp $sourceTemp -Size (Get-IRTypeSize -Type $type)
  $script:TempDepth--
  return
 }
 if(Test-IRFatValueType -Type $type){
  $sourceSlot=Get-IRSlotPosition -Value $Value
  Emit-LoadRaxFrame -SlotPosition $sourceSlot
  Emit-LoadRcxFrame -SlotPosition $DestinationTemp
  Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0x01))
  Emit-LoadEdxFrame -SlotPosition ($sourceSlot+8)
  Emit-Bytes -Bytes ([byte[]]@(0x89,0x51,0x08))
  return
 }
 if(Test-PointerType -Type $type){
  $definition=Get-IRDefinition -Value $Value
  if([string]$definition.Op -ceq 'Alloca'){
   # An Alloca virtual register carries the address itself. Do not load the
   # bytes at that address and accidentally store them as a pointer.
   Emit-IRAddressRax -Value $Value
   Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC2)) # R10 = source address
   Emit-LoadRaxFrame -SlotPosition $DestinationTemp
   Emit-Bytes -Bytes ([byte[]]@(0x4C,0x89,0x10)) # [destination] = R10
  }else{
   $valueSlot=Get-IRSlotPosition -Value $Value
   Emit-LoadRaxFrame -SlotPosition $DestinationTemp
   Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC2))
   Emit-LoadRaxFrame -SlotPosition $valueSlot
   Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0x02))
  }
  return
 }
 Emit-LoadRaxFrame -SlotPosition $DestinationTemp
 Emit-StorePrimitiveAtAddress -Type $type -ValueSlot (Get-IRSlotPosition -Value $Value)
}
function Emit-IRLoadFromAddress {
 param([object]$Instruction,[int]$AddressTemp)
 $type=[string]$Instruction.Type
 $dest=Get-IRSlotPosition -Value $Instruction
 if(Test-StructType -Type $type){
  $base=[int]$script:TempDepth
  $sourceTemp=Get-TempSlotPosition -Depth $base
  $destTemp=Get-TempSlotPosition -Depth ($base+1)
  $script:TempDepth=$base+2
  Emit-LoadRaxFrame -SlotPosition $AddressTemp
  Emit-StoreRaxFrame -SlotPosition $sourceTemp
  Emit-LeaRaxFrame -SlotPosition $dest
  Emit-StoreRaxFrame -SlotPosition $destTemp
  Emit-IRCopyMemory -DestinationTemp $destTemp -SourceTemp $sourceTemp -Size (Get-IRTypeSize -Type $type)
  $script:TempDepth=$base
  return
 }
 if(Test-IRFatValueType -Type $type){
  Emit-LoadRaxFrame -SlotPosition $AddressTemp
  Emit-Bytes -Bytes ([byte[]]@(0x48,0x8B,0x00))
  Emit-StoreRaxFrame -SlotPosition $dest
  Emit-LoadRaxFrame -SlotPosition $AddressTemp
  Emit-Bytes -Bytes ([byte[]]@(0x8B,0x50,0x08))
  Emit-StoreEdxFrame -SlotPosition ($dest+8)
  return
 }
 Emit-LoadRaxFrame -SlotPosition $AddressTemp
 if(Test-PointerType -Type $type){Emit-Bytes -Bytes ([byte[]]@(0x48,0x8B,0x00));Emit-StoreRaxFrame -SlotPosition $dest;return}
 Emit-LoadPrimitiveAtAddress -Type $type
 Emit-StoreRaxFrame -SlotPosition $dest
}
function Emit-IRStoreInstruction {
 param([object]$Instruction)
 $operands=@($Instruction.Operands)
 if($operands.Count -ne 2){throw 'IR Store selector requires exactly two operands.'}
 # The entry Store for an indirect struct parameter initializes an alias,
 # not a new aggregate object. The prologue already preserved the caller's
 # object address in the parameter slot; copying the Param pointer as bytes
 # would overwrite the first eight bytes of the caller's struct.
 if($null -ne $Instruction.Metadata.PSObject.Properties['ParameterSlot']){
  $destinationDefinition=Get-IRDefinition -Value $operands[0]
  $sourceDefinition=Get-IRDefinition -Value $operands[1]
  if([string]$destinationDefinition.Op -ceq 'Alloca' -and [string]$sourceDefinition.Op -ceq 'Param'){
   $local=Get-IRLocalSlot -Slot ([int]$destinationDefinition.Metadata.Slot)
   if([string]$local.StorageMode -ceq 'IndirectParameter' -and (Test-StructType -Type ([string]$local.Type))){return}
  }
 }
 $base=[int]$script:TempDepth
 $destTemp=Get-TempSlotPosition -Depth $base
 $script:TempDepth=$base+1
 Emit-IRAddressRax -Value $operands[0]
 Emit-StoreRaxFrame -SlotPosition $destTemp
 Emit-IRCopyValueToAddress -Value $operands[1] -DestinationTemp $destTemp
 $script:TempDepth=$base
}
function Emit-IRZeroAggregate {
 param([int]$SlotPosition,[int]$Size)
 $offset=0;$remaining=$Size
 while($remaining -ge 4){
  Emit-Bytes -Bytes ([byte[]]@(0xC7,0x85))
  Emit-I32 -Value (Get-FrameDisp -SlotPosition ($SlotPosition+$offset))
  Emit-I32 -Value 0
  $offset+=4;$remaining-=4
 }
 if($remaining -ge 2){
  Emit-Bytes -Bytes ([byte[]]@(0x66,0xC7,0x85))
  Emit-I32 -Value (Get-FrameDisp -SlotPosition ($SlotPosition+$offset))
  Emit-Bytes -Bytes ([byte[]]@(0,0))
  $offset+=2;$remaining-=2
 }
 if($remaining -eq 1){
  Emit-Bytes -Bytes ([byte[]]@(0xC6,0x85))
  Emit-I32 -Value (Get-FrameDisp -SlotPosition ($SlotPosition+$offset))
  Emit-Bytes -Bytes ([byte[]]@(0))
 }
}
function Emit-IRAggregateInit {
 param([object]$Instruction)
 $type=[string]$Instruction.Type;$layout=$script:StructTypes[$type]
 if($null -eq $layout){throw "IR AggregateInit refers to unknown struct $type."}
 $dest=Get-IRSlotPosition -Value $Instruction
 Emit-IRZeroAggregate -SlotPosition $dest -Size ([int]$layout.Size)
 $fields=@($Instruction.Metadata.Fields);$values=@($Instruction.Operands)
 if($fields.Count -ne $values.Count){throw "IR AggregateInit field/operand count mismatch for $type."}
 for($i=0;$i -lt $fields.Count;$i++){
  $field=$fields[$i];$fieldType=[string]$field.Type;$value=$values[$i]
  $base=[int]$script:TempDepth;$destTemp=Get-TempSlotPosition -Depth $base
  $script:TempDepth=$base+1
  Emit-LeaRaxFrame -SlotPosition ($dest+[int]$field.Offset)
  Emit-StoreRaxFrame -SlotPosition $destTemp
  Emit-IRCopyValueToAddress -Value $value -DestinationTemp $destTemp
  $script:TempDepth=$base
 }
}
function Emit-IRConst {
 param([object]$Instruction)
 $type=[string]$Instruction.Type;$value=$Instruction.Metadata.Constant
 $slot=Get-IRSlotPosition -Value $Instruction
 if($type -ceq 'String'){
  $poolId=[string]$Instruction.Metadata.PoolId
  if(-not $script:IRDataByPool.ContainsKey($poolId)){throw "IR string constant references absent pool ID '$poolId'."}
  $item=$script:IRDataByPool[$poolId]
  Emit-DataAddress -DataItem $item
  Emit-Bytes -Bytes ([byte[]]@(0xBA))
  Emit-I32 -Value ([int]([System.Text.Encoding]::ASCII.GetByteCount([string]$item.Value)))
  Emit-StoreRaxFrame -SlotPosition $slot
  Emit-StoreEdxFrame -SlotPosition ($slot+8)
  return
 }
 if($type -ceq 'Boolean'){
  $n=[int]([bool]$value);Emit-Bytes -Bytes ([byte[]]@(0xB8));Emit-I32 -Value $n
  Emit-StoreRaxFrame -SlotPosition $slot;return
 }
 $info=Get-PrimitiveTypeInfo -Type $type
 if($type -ceq 'UInt64'){
  # Parse the unsigned domain without first narrowing through Int64.
  $u=[UInt64]::Parse([string]$value,[Globalization.NumberStyles]::Integer,[Globalization.CultureInfo]::InvariantCulture)
  Emit-Bytes -Bytes ([byte[]]@(0x48,0xB8));Emit-Bytes -Bytes ([BitConverter]::GetBytes([UInt64]$u))
 }else{
  if($null -eq $value){$n=[Int64]0}else{$n=[Int64]$value}
  if($type -eq 'Integer' -or ($null -ne $info -and $info.Size -le 4)){
   Emit-Bytes -Bytes ([byte[]]@(0xB8));Emit-I32 -Value $n
  }else{
   Emit-Bytes -Bytes ([byte[]]@(0x48,0xB8));Emit-Bytes -Bytes ([BitConverter]::GetBytes([Int64]$n))
  }
 }
 Emit-StoreRaxFrame -SlotPosition $slot
}
function Emit-IRParam {
 param([object]$Instruction)
 $index=[int]$Instruction.Metadata.Index
 $parameter=@($script:IRCurrentFunction.Parameters|Where-Object{[int]$_.Index -eq $index}|Select-Object -First 1)
 if($parameter.Count -ne 1){throw "IR Param selector cannot find parameter index $index."}
 $local=Get-IRLocalSlot -Slot ([int]$parameter[0].Slot)
 $sourceSlot=[int]$local.SlotPosition;$dest=Get-IRSlotPosition -Value $Instruction
 $type=[string]$Instruction.Type
 if([bool]$parameter[0].Indirect){
  if(Test-StructType -Type $type){
   # Sharnou internal struct parameters are by-reference. The incoming ABI
   # qword is the caller's object address; preserve it as the Param value.
   Emit-LoadRaxFrame -SlotPosition $sourceSlot
   Emit-StoreRaxFrame -SlotPosition $dest
   return
  }
  if(Test-IRFatValueType -Type $type){
   Emit-LoadRaxFrame -SlotPosition $sourceSlot
   Emit-Bytes -Bytes ([byte[]]@(0x48,0x8B,0x00))
   Emit-StoreRaxFrame -SlotPosition $dest
   Emit-LoadRaxFrame -SlotPosition $sourceSlot
   Emit-Bytes -Bytes ([byte[]]@(0x8B,0x50,0x08))
   Emit-StoreEdxFrame -SlotPosition ($dest+8)
   return
  }
 }
 Emit-LoadRaxFrame -SlotPosition $sourceSlot
 Emit-StoreRaxFrame -SlotPosition $dest
}
function Emit-IRAddressInstruction {
 param([object]$Instruction)
 $ops=@($Instruction.Operands);$slot=Get-IRSlotPosition -Value $Instruction
 switch([string]$Instruction.Op){
  'FieldAddr' {
   if($ops.Count -ne 1){throw 'IR FieldAddr requires one base pointer.'}
   Emit-IRAddressRax -Value $ops[0]
   $off=[int]$Instruction.Metadata.Offset
   if($off -ne 0){Emit-Bytes -Bytes ([byte[]]@(0x48,0x05));Emit-I32 -Value $off}
   Emit-StoreRaxFrame -SlotPosition $slot
  }
  'IndexAddr' {
   if($ops.Count -ne 2){throw 'IR IndexAddr requires a descriptor and index.'}
   $base=[int]$script:TempDepth;$ptr=Get-TempSlotPosition -Depth $base;$idx=Get-TempSlotPosition -Depth ($base+1)
   $script:TempDepth=$base+2
   Emit-IRLoadDescriptor -Value $ops[0]
   Emit-StoreRaxFrame -SlotPosition $ptr
   Emit-IRLoadCheckedIndex32 -Value $ops[1]
   Emit-StoreEaxFrame -SlotPosition $idx
   Emit-LoadRaxFrame -SlotPosition $ptr
   Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0x8D));Emit-I32 -Value (Get-FrameDisp -SlotPosition $idx)
   $elementSize=Get-IRTypeSize -Type ([string]$Instruction.Metadata.ElementType);if($elementSize -gt 1){Emit-Bytes -Bytes ([byte[]]@(0x48,0x69,0xC9));Emit-I32 -Value $elementSize}
   Emit-Bytes -Bytes ([byte[]]@(0x48,0x01,0xC8))
   Emit-StoreRaxFrame -SlotPosition $slot
   $script:TempDepth=$base
  }
 }
}
function Emit-IRBinary {
 param([object]$Instruction)
 $ops=@($Instruction.Operands);$type=[string]$Instruction.Type;$info=Get-PrimitiveTypeInfo -Type $type
 if($ops.Count -ne 2 -or $null -eq $info){throw "IR $($Instruction.Op) selector requires two numeric operands."}
 $base=[int]$script:TempDepth;$left=Get-TempSlotPosition -Depth $base
 $script:TempDepth=$base+1
 Emit-IRLoadValueRax -Value $ops[0];Emit-StoreRaxFrame -SlotPosition $left
 Emit-IRLoadValueRax -Value $ops[1]
 if($info.Size -eq 8){Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2));Emit-LoadRaxFrame -SlotPosition $left}
 else{Emit-Bytes -Bytes ([byte[]]@(0x89,0xC1));Emit-LoadEaxFrame -SlotPosition $left}
 switch([string]$Instruction.Op){
  'Add' {if($info.Size -eq 8){Emit-Bytes -Bytes ([byte[]]@(0x48,0x01,0xD0))}else{Emit-Bytes -Bytes ([byte[]]@(0x01,0xC8))};if($type -ceq 'Integer'){Emit-JumpConditional -ConditionCode 0x80 -Label '__runtime_fail'}}
  'Subtract' {if($info.Size -eq 8){Emit-Bytes -Bytes ([byte[]]@(0x48,0x29,0xD0))}else{Emit-Bytes -Bytes ([byte[]]@(0x29,0xC8))};if($type -ceq 'Integer'){Emit-JumpConditional -ConditionCode 0x80 -Label '__runtime_fail'}}
  'Multiply' {if($info.Size -eq 8){Emit-Bytes -Bytes ([byte[]]@(0x48,0x0F,0xAF,0xC2))}else{Emit-Bytes -Bytes ([byte[]]@(0x0F,0xAF,0xC1))};if($type -ceq 'Integer'){Emit-JumpConditional -ConditionCode 0x80 -Label '__runtime_fail'}}
  'Divide' {
   if($info.Size -eq 8){
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xD1,0x48,0x85,0xC9));Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
    if($info.Signed){
     $divideSafe=New-UniqueLabel -Prefix 'ir_div64_safe'
     Emit-Bytes -Bytes ([byte[]]@(0x48,0xBA));Emit-Bytes -Bytes ([BitConverter]::GetBytes([Int64]::MinValue))
     Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xD0));Emit-JumpConditional -ConditionCode 0x85 -Label $divideSafe
     Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xF9,0xFF));Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
     Mark-CodeLabel -Label $divideSafe
     Emit-Bytes -Bytes ([byte[]]@(0x48,0x99,0x48,0xF7,0xF9))
    }else{Emit-Bytes -Bytes ([byte[]]@(0x31,0xD2,0x48,0xF7,0xF1))}
   }else{
    Emit-Bytes -Bytes ([byte[]]@(0x85,0xC9));Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
    if($info.Signed){
     $divideSafe=New-UniqueLabel -Prefix 'ir_div32_safe'
     Emit-Bytes -Bytes ([byte[]]@(0x3D,0x00,0x00,0x00,0x80));Emit-JumpConditional -ConditionCode 0x85 -Label $divideSafe
     Emit-Bytes -Bytes ([byte[]]@(0x83,0xF9,0xFF));Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
     Mark-CodeLabel -Label $divideSafe
     Emit-Bytes -Bytes ([byte[]]@(0x99,0xF7,0xF9))
    }else{Emit-Bytes -Bytes ([byte[]]@(0x31,0xD2,0xF7,0xF1))}
   }
  }
 }
 if($info.Size -lt 8 -and -not [bool]$info.Boolean){Emit-NormalizePrimitiveEax -Type $type;Emit-ExtendPrimitiveToRax -Type $type}
 Emit-IRSaveResult -Instruction $Instruction
 $script:TempDepth=$base
}
function Emit-IRCompare {
 param([object]$Instruction)
 $ops=@($Instruction.Operands);if($ops.Count -ne 2){throw 'IR Compare requires two operands.'}
 $leftType=[string]$ops[0].Type;$info=Get-PrimitiveTypeInfo -Type $leftType
 if($null -eq $info){throw "IR Compare type '$leftType' is not a supported scalar primitive."}
 $base=[int]$script:TempDepth;$left=Get-TempSlotPosition -Depth $base
 $script:TempDepth=$base+1
 Emit-IRLoadValueRax -Value $ops[0];Emit-StoreRaxFrame -SlotPosition $left
 Emit-IRLoadValueRax -Value $ops[1]
 if($info.Size -eq 8){Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2));Emit-LoadRaxFrame -SlotPosition $left;Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xD0))}
 else{Emit-Bytes -Bytes ([byte[]]@(0x89,0xC1));Emit-LoadEaxFrame -SlotPosition $left;Emit-Bytes -Bytes ([byte[]]@(0x39,0xC8))}
 $unsigned=-not [bool]$info.Signed
 $cc=switch([string]$Instruction.Metadata.Operator){
  '<' {if($unsigned){0x92}else{0x9C}}
  '>' {if($unsigned){0x97}else{0x9F}}
  '<=' {if($unsigned){0x96}else{0x9E}}
  '>=' {if($unsigned){0x93}else{0x9D}}
  '==' {0x94}
  '!=' {0x95}
  default {throw "IR Compare has unsupported operator '$($Instruction.Metadata.Operator)'."}
 }
 Emit-Bytes -Bytes ([byte[]]@(0x0F,[byte]$cc,0xC0,0x0F,0xB6,0xC0))
 Emit-StoreRaxFrame -SlotPosition (Get-IRSlotPosition -Value $Instruction)
 $script:TempDepth=$base
}
function Emit-IRCast {
 param([object]$Instruction)
 $source=$Instruction.Operands[0];$srcInfo=Get-PrimitiveTypeInfo -Type ([string]$source.Type);$dstInfo=Get-PrimitiveTypeInfo -Type ([string]$Instruction.Type)
 if($null -eq $srcInfo -or $null -eq $dstInfo){throw 'IR cast selector requires primitive numeric source and target.'}
 Emit-IRLoadValueRax -Value $source
 if($srcInfo.Size -lt 8 -and -not [bool]$srcInfo.Boolean){Emit-NormalizePrimitiveEax -Type ([string]$source.Type);Emit-ExtendPrimitiveToRax -Type ([string]$source.Type)}
 if([string]$Instruction.Op -ceq 'CheckedCast' -and $srcInfo.Size -gt $dstInfo.Size){
  if($dstInfo.Signed){
   if($srcInfo.Signed){
    $bits=[int]$dstInfo.Size*8;$min=-([System.Numerics.BigInteger]::One -shl ($bits-1));$max=([System.Numerics.BigInteger]::One -shl ($bits-1))
    Emit-Bytes -Bytes ([byte[]]@(0x48,0xBA));Emit-Bytes -Bytes ([BitConverter]::GetBytes([Int64]$min));Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xD0));Emit-JumpConditional -ConditionCode 0x8C -Label '__runtime_fail'
    Emit-Bytes -Bytes ([byte[]]@(0x48,0xBA));Emit-Bytes -Bytes ([BitConverter]::GetBytes([Int64]$max));Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xD0));Emit-JumpConditional -ConditionCode 0x8D -Label '__runtime_fail'
   }else{
    $limit=[UInt64]([System.Numerics.BigInteger]::One -shl (([int]$dstInfo.Size*8)-1))
    Emit-Bytes -Bytes ([byte[]]@(0x48,0xBA));Emit-Bytes -Bytes ([BitConverter]::GetBytes($limit));Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xD0));Emit-JumpConditional -ConditionCode 0x83 -Label '__runtime_fail'
   }
  }elseif($srcInfo.Signed){
   Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0));Emit-JumpConditional -ConditionCode 0x88 -Label '__runtime_fail'
   $limit=[UInt64]([System.Numerics.BigInteger]::One -shl ([int]$dstInfo.Size*8))
   Emit-Bytes -Bytes ([byte[]]@(0x48,0xBA));Emit-Bytes -Bytes ([BitConverter]::GetBytes($limit));Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xD0));Emit-JumpConditional -ConditionCode 0x83 -Label '__runtime_fail'
  }
 }
 if($dstInfo.Size -ne 8){Emit-NormalizePrimitiveEax -Type ([string]$Instruction.Type);Emit-ExtendPrimitiveToRax -Type ([string]$Instruction.Type)}
 Emit-IRSaveResult -Instruction $Instruction
}
function Emit-IRBoundsCheck {
 param([object]$Instruction)
 $ops=@($Instruction.Operands);if($ops.Count -lt 2 -or $ops.Count -gt 3){throw 'IR BoundsCheck has invalid operand count.'}
 $base=[int]$script:TempDepth;$len=Get-TempSlotPosition -Depth $base;$a=Get-TempSlotPosition -Depth ($base+1);$z=Get-TempSlotPosition -Depth ($base+2)
 $script:TempDepth=$base+3
 Emit-IRLoadDescriptor -Value $ops[0];Emit-StoreEdxFrame -SlotPosition $len
 if($ops.Count -eq 2){
  Emit-IRLoadCheckedIndex32 -Value $ops[1]
  Emit-StoreEaxFrame -SlotPosition $a
  Emit-Bytes -Bytes ([byte[]]@(0x3B,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition $len)
  Emit-JumpConditional -ConditionCode 0x83 -Label '__runtime_fail'
 }else{
  Emit-IRLoadCheckedIndex32 -Value $ops[1];Emit-StoreEaxFrame -SlotPosition $a
  Emit-IRLoadCheckedIndex32 -Value $ops[2];Emit-StoreEaxFrame -SlotPosition $z
  Emit-LoadEaxFrame -SlotPosition $a;Emit-Bytes -Bytes ([byte[]]@(0x3B,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition $z);Emit-JumpConditional -ConditionCode 0x87 -Label '__runtime_fail'
  Emit-LoadEaxFrame -SlotPosition $z;Emit-Bytes -Bytes ([byte[]]@(0x3B,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition $len);Emit-JumpConditional -ConditionCode 0x87 -Label '__runtime_fail'
 }
 $script:TempDepth=$base
}
function Emit-IRLoadCheckedIndex32 {
 param([object]$Value)
 $info=Get-PrimitiveTypeInfo -Type ([string]$Value.Type)
 if($null -eq $info -or [bool]$info.Boolean){throw "IR index/length must be numeric, got $($Value.Type)."}
 Emit-IRLoadValueRax -Value $Value
 if([bool]$info.Signed){Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0));Emit-JumpConditional -ConditionCode 0x88 -Label '__runtime_fail'}
 if([int]$info.Size -eq 8){Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2,0x48,0xC1,0xEA,0x20,0x48,0x85,0xD2));Emit-JumpConditional -ConditionCode 0x85 -Label '__runtime_fail'}
}
function Emit-IRArrayAlloc {
 param([object]$Instruction)
 $operand=$Instruction.Operands[0];$base=[int]$script:TempDepth;$length=Get-TempSlotPosition -Depth $base;$size=Get-TempSlotPosition -Depth ($base+1)
 $script:TempDepth=$base+2
 Emit-IRLoadCheckedIndex32 -Value $operand
 Emit-Bytes -Bytes ([byte[]]@(0x3D));Emit-I32 -Value 0x00100000;Emit-JumpConditional -ConditionCode 0x87 -Label '__runtime_fail'
 Emit-StoreEaxFrame -SlotPosition $length
 $element=[string]$Instruction.Metadata.ElementType;$elSize=Get-IRTypeSize -Type $element
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xC0))
 if($elSize -gt 1){Emit-Bytes -Bytes ([byte[]]@(0x48,0x69,0xC0));Emit-I32 -Value $elSize;Emit-JumpConditional -ConditionCode 0x80 -Label '__runtime_fail'}
 $nz=New-UniqueLabel -Prefix 'ir_array_nonzero';Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0));Emit-JumpConditional -ConditionCode 0x85 -Label $nz;Emit-Bytes -Bytes ([byte[]]@(0x48,0xC7,0xC0,0x01,0x00,0x00,0x00));Mark-CodeLabel -Label $nz
 Emit-StoreRaxFrame -SlotPosition $size
 Emit-HeapBufferAllocation -ByteCountSlot $size
 $dest=Get-IRSlotPosition -Value $Instruction;Emit-StoreRaxFrame -SlotPosition $dest;Emit-LoadEdxFrame -SlotPosition $length;Emit-StoreEdxFrame -SlotPosition ($dest+8)
 $script:TempDepth=$base
}
function Emit-IRSliceMake {
 param([object]$Instruction)
 $ops=@($Instruction.Operands)
 $base=[int]$script:TempDepth
 $ptr=Get-TempSlotPosition -Depth $base
 $len=Get-TempSlotPosition -Depth ($base+1)
 $start=Get-TempSlotPosition -Depth ($base+2)
 $end=Get-TempSlotPosition -Depth ($base+3)
 $script:TempDepth=$base+4
 Emit-IRLoadDescriptor -Value $ops[0]
 Emit-StoreRaxFrame -SlotPosition $ptr
 Emit-StoreEdxFrame -SlotPosition $len
 Emit-IRLoadCheckedIndex32 -Value $ops[1]
 Emit-StoreEaxFrame -SlotPosition $start
 Emit-IRLoadCheckedIndex32 -Value $ops[2]
 Emit-StoreEaxFrame -SlotPosition $end
 $element=Get-SliceElementType -Type ([string]$Instruction.Type)
 Emit-LoadEaxFrame -SlotPosition $start
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xC0))
 $elementSize=Get-IRTypeSize -Type $element;if($elementSize -gt 1){Emit-Bytes -Bytes ([byte[]]@(0x48,0x69,0xC0));Emit-I32 -Value $elementSize}
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x03,0x85))
 Emit-I32 -Value (Get-FrameDisp -SlotPosition $ptr)
 $dest=Get-IRSlotPosition -Value $Instruction
 Emit-StoreRaxFrame -SlotPosition $dest
 Emit-LoadEaxFrame -SlotPosition $end
 Emit-Bytes -Bytes ([byte[]]@(0x2B,0x85))
 Emit-I32 -Value (Get-FrameDisp -SlotPosition $start)
 Emit-Bytes -Bytes ([byte[]]@(0x89,0xC2))
 Emit-StoreEdxFrame -SlotPosition ($dest+8)
 $script:TempDepth=$base
}
function Emit-IRWriteBuffer {
 param([int]$PointerSlot,[int]$LengthSlot)
 Emit-LoadRcxFrame -SlotPosition 0x78
 Emit-LoadRdxFrame -SlotPosition $PointerSlot
 Emit-LoadEaxFrame -SlotPosition $LengthSlot
 Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC0))
 Emit-LeaR9Frame -SlotPosition 0x70
 Emit-Win64CallIat -TargetRva ([UInt32]0x3078) -StackArguments @(@{Kind='Immediate';Value=0})
 Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0));Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
}
function Emit-IRPrintString {
 param([object]$Value)
 $slot=Get-IRSlotPosition -Value $Value
 Emit-IRWriteBuffer -PointerSlot $slot -LengthSlot ($slot+8)
 $newline=$script:IRDataByPool['runtime.print_newline']
 Emit-DataAddress -DataItem $newline
 $ptrTemp=Get-TempSlotPosition -Depth $script:TempDepth
 $script:TempDepth++
 Emit-StoreRaxFrame -SlotPosition $ptrTemp
 Emit-LoadRcxFrame -SlotPosition 0x78;Emit-LoadRdxFrame -SlotPosition $ptrTemp
 Emit-Bytes -Bytes ([byte[]]@(0x41,0xB8,0x02,0x00,0x00,0x00))
 Emit-LeaR9Frame -SlotPosition 0x70
 Emit-Win64CallIat -TargetRva ([UInt32]0x3078) -StackArguments @(@{Kind='Immediate';Value=0})
 Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0));Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
 $script:TempDepth--
}
function Emit-IRPrintInteger {
 param([object]$Value)
 $type=[string]$Value.Type;$info=Get-PrimitiveTypeInfo -Type $type;if($null -eq $info){throw "IR Print does not support scalar type '$type'."}
 Emit-IRLoadValueRax -Value $Value
 $signed64=($info.Size -eq 8 -and $info.Signed)
 if($signed64){
  $positive=New-UniqueLabel -Prefix 'ir_print_i64_positive';$ready=New-UniqueLabel -Prefix 'ir_print_i64_ready'
  Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0));Emit-JumpConditional -ConditionCode 0x89 -Label $positive
  Emit-Bytes -Bytes ([byte[]]@(0xC7,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition 0x68);Emit-I32 -Value 1;Emit-Bytes -Bytes ([byte[]]@(0x48,0xF7,0xD8));Emit-Jump -Label $ready
  Mark-CodeLabel -Label $positive;Emit-Bytes -Bytes ([byte[]]@(0xC7,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition 0x68);Emit-I32 -Value 0;Mark-CodeLabel -Label $ready
  Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC0));$format=Register-DataConstant -Value '%I64u'
  Emit-LeaRcxFrame -SlotPosition 0x30;Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC1,0x01));Emit-DataAddress -DataItem $format;Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2));Emit-CallIat -TargetRva ([UInt32]0x3090)
  Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0));Emit-JumpConditional -ConditionCode 0x8E -Label '__runtime_fail';Emit-StoreEaxFrame -SlotPosition 0x74
  $noSign=New-UniqueLabel -Prefix 'ir_print_i64_nosign';$done=New-UniqueLabel -Prefix 'ir_print_i64_done'
  Emit-LoadEaxFrame -SlotPosition 0x68;Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0));Emit-JumpConditional -ConditionCode 0x84 -Label $noSign
  Emit-LeaRaxFrame -SlotPosition 0x30;Emit-Bytes -Bytes ([byte[]]@(0xC6,0x00,0x2D));Emit-StoreRaxFrame -SlotPosition 0x60
  Emit-LoadEaxFrame -SlotPosition 0x74;Emit-Bytes -Bytes ([byte[]]@(0xFF,0xC0));Emit-StoreEaxFrame -SlotPosition 0x74;Emit-Jump -Label $done
  Mark-CodeLabel -Label $noSign;Emit-LeaRaxFrame -SlotPosition 0x30;Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC0,0x01));Emit-StoreRaxFrame -SlotPosition 0x60
  Mark-CodeLabel -Label $done
 }else{
  if($info.Size -eq 8){$formatText='%I64u';Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC0))}
  else{$formatText=if($info.Boolean -or $info.Signed){'%d'}else{'%u'};Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC0))}
  $format=Register-DataConstant -Value $formatText
  Emit-LeaRcxFrame -SlotPosition 0x30;Emit-DataAddress -DataItem $format;Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2));Emit-CallIat -TargetRva ([UInt32]0x3090)
  Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0));Emit-JumpConditional -ConditionCode 0x8E -Label '__runtime_fail';Emit-StoreEaxFrame -SlotPosition 0x74
  Emit-LeaRaxFrame -SlotPosition 0x30;Emit-StoreRaxFrame -SlotPosition 0x60
 }
 Emit-LoadRaxFrame -SlotPosition 0x60;Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2));Emit-LoadEaxFrame -SlotPosition 0x74
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xC0,0x48,0x01,0xC2,0xC6,0x02,0x0D,0xC6,0x42,0x01,0x0A))
 Emit-LoadRcxFrame -SlotPosition 0x78;Emit-LoadRdxFrame -SlotPosition 0x60;Emit-LoadEaxFrame -SlotPosition 0x74
 Emit-Bytes -Bytes ([byte[]]@(0x83,0xC0,0x02,0x41,0x89,0xC0));Emit-LeaR9Frame -SlotPosition 0x70
 Emit-Win64CallIat -TargetRva ([UInt32]0x3078) -StackArguments @(@{Kind='Immediate';Value=0})
 Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0));Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
}
function Emit-IRBuiltinArguments {
 param([object[]]$Values,[int]$BaseDepth)
 for($i=0;$i -lt $Values.Count;$i++){
  $value=$Values[$i];$slot=Get-TempSlotPosition -Depth ($BaseDepth+$i)
  if(Test-IRFatValueType -Type ([string]$value.Type)){Emit-IRLoadDescriptor -Value $value;Emit-StoreRaxFrame -SlotPosition $slot;Emit-StoreEdxFrame -SlotPosition ($slot+8)}
  else{Emit-IRLoadValueRax -Value $value;Emit-StoreRaxFrame -SlotPosition $slot}
  $script:TempDepth=$BaseDepth+$i+1
 }
}
function Emit-IRBuiltinCall {
    param([object]$Instruction)
    $Node=[pscustomobject]@{Builtin=[string]$Instruction.Metadata.Builtin;Arguments=@($Instruction.Operands);Line=0;Column=0}
    $baseDepth = [int]$script:TempDepth
    $argSlots = [System.Collections.Generic.List[int]]::new()
    switch ($Node.Builtin) {
        'AbiNonvolatileProbe' {
            Emit-NonvolatileRegisterProbe -Node $Node -BaseDepth $baseDepth
            $script:TempDepth = $baseDepth
            Emit-IRSaveResult -Instruction $Instruction
            return
        }
        'StringLength' {
            Emit-IRLoadDescriptor -Value $Instruction.Operands[0]
            Emit-Bytes -Bytes ([byte[]]@(0x89, 0xD0))
            Emit-IRSaveResult -Instruction $Instruction
            return
        }
        'CommandLine' {
            $pointerSlot=Get-TempSlotPosition -Depth $baseDepth
            $script:TempDepth=$baseDepth+1
            Emit-Win64CallIat -TargetRva ([UInt32]0x3190) # GetCommandLineA
            Emit-StoreRaxFrame -SlotPosition $pointerSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC1)) # RCX = command line
            Emit-Win64CallIat -TargetRva ([UInt32]0x31A0) # lstrlenA
            Emit-Bytes -Bytes ([byte[]]@(0x89,0xC2)) # EDX = byte length
            Emit-LoadRaxFrame -SlotPosition $pointerSlot
            $script:TempDepth=$baseDepth
            Emit-IRSaveResult -Instruction $Instruction
            return
        }
        'Log' {
            Emit-IRPrintString -Value $Instruction.Operands[0]
            Emit-Bytes -Bytes ([byte[]]@(0xB8, 0x01, 0x00, 0x00, 0x00))
            Emit-IRSaveResult -Instruction $Instruction
            return
        }
        'StringEqual' {
            Emit-IRBuiltinArguments -Values @($Instruction.Operands) -BaseDepth $baseDepth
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
            Emit-IRSaveResult -Instruction $Instruction
            return
        }
    }
    Emit-IRBuiltinArguments -Values @($Instruction.Operands) -BaseDepth $baseDepth
    for ($i = 0; $i -lt $Instruction.Operands.Count; $i++) { $argSlots.Add((Get-TempSlotPosition -Depth ($baseDepth + $i))) }
    switch ($Node.Builtin) {
        'ReadFile' {
            $pathSlot=$argSlots[0]
            $handleSlot=Get-TempSlotPosition -Depth ($baseDepth+1)
            $lengthSlot=Get-TempSlotPosition -Depth ($baseDepth+2)
            $sizeSlot=Get-TempSlotPosition -Depth ($baseDepth+3)
            $bufferSlot=Get-TempSlotPosition -Depth ($baseDepth+4)
            $fileSizeScratch=$script:ActiveContext.ScratchPosition
            $readCountScratch=$script:ActiveContext.ScratchPosition+0x1000
            $script:TempDepth=$baseDepth+5
            Emit-CreateFileForPath -PathSlot $pathSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xF8,0xFF)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
            Emit-StoreRaxFrame -SlotPosition $handleSlot
            Emit-LoadRcxFrame -SlotPosition $handleSlot
            Emit-LeaRdxFrame -SlotPosition $fileSizeScratch
            Emit-Win64CallIat -TargetRva ([UInt32]0x30A8) # GetFileSizeEx
            Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x83,0xBD)); Emit-I32 -Value (Get-FrameDisp -SlotPosition ($fileSizeScratch+4))
            Emit-Bytes -Bytes ([byte[]]@(0x00)); Emit-JumpConditional -ConditionCode 0x85 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x81,0xBD)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $fileSizeScratch)
            Emit-I32 -Value 0x00100000; Emit-JumpConditional -ConditionCode 0x87 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x8B,0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $fileSizeScratch)
            Emit-StoreEaxFrame -SlotPosition $lengthSlot
            Emit-Bytes -Bytes ([byte[]]@(0x83,0xC0,0x01,0x89,0xC0))
            Emit-StoreRaxFrame -SlotPosition $sizeSlot
            Emit-HeapBufferAllocation -ByteCountSlot $sizeSlot
            Emit-StoreRaxFrame -SlotPosition $bufferSlot
            Emit-LoadRcxFrame -SlotPosition $handleSlot
            Emit-LoadRdxFrame -SlotPosition $bufferSlot
            Emit-LoadEaxFrame -SlotPosition $lengthSlot
            Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC0))
            Emit-LeaR9Frame -SlotPosition $readCountScratch
            Emit-Win64CallIat -TargetRva ([UInt32]0x30B0) -StackArguments @(@{Kind='Immediate';Value=0}) # ReadFile
            Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x8B,0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $readCountScratch)
            Emit-StoreEaxFrame -SlotPosition $lengthSlot
            Emit-LoadRaxFrame -SlotPosition $bufferSlot
            Emit-LoadEdxFrame -SlotPosition $lengthSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xD2,0x48,0x01,0xD0,0xC6,0x00,0x00))
            Emit-LoadRcxFrame -SlotPosition $handleSlot
            Emit-Win64CallIat -TargetRva ([UInt32]0x30B8) # CloseHandle
            Emit-LoadRaxFrame -SlotPosition $bufferSlot
            Emit-LoadEdxFrame -SlotPosition $lengthSlot
            $script:TempDepth=$baseDepth
            Emit-IRSaveResult -Instruction $Instruction
            return
        }
        'WriteFile' {
            $pathSlot=$argSlots[0]; $contentSlot=$argSlots[1]
            $handleSlot=Get-TempSlotPosition -Depth ($baseDepth+2)
            $writtenScratch=$script:ActiveContext.ScratchPosition+0x1000
            $script:TempDepth=$baseDepth+3
            Emit-LoadRaxFrame -SlotPosition $pathSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC1,0xBA,0x00,0x00,0x00,0x40,0x45,0x33,0xC0,0x45,0x33,0xC9))
            Emit-Win64CallIat -TargetRva ([UInt32]0x30A0) -StackArguments @(
                @{Kind='Immediate';Value=2},
                @{Kind='Immediate';Value=0x80},
                @{Kind='Immediate';Value=0}
            ) # CreateFileA, CREATE_ALWAYS
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xF8,0xFF)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
            Emit-StoreRaxFrame -SlotPosition $handleSlot
            Emit-LoadRcxFrame -SlotPosition $handleSlot
            Emit-LoadRdxFrame -SlotPosition $contentSlot
            Emit-LoadEaxFrame -SlotPosition ($contentSlot+8)
            Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC0))
            Emit-LeaR9Frame -SlotPosition $writtenScratch
            Emit-Win64CallIat -TargetRva ([UInt32]0x3078) -StackArguments @(@{Kind='Immediate';Value=0}) # WriteFile
            Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
            Emit-LoadRcxFrame -SlotPosition $handleSlot
            Emit-Win64CallIat -TargetRva ([UInt32]0x30B8) # CloseHandle
            Emit-Bytes -Bytes ([byte[]]@(0x8B,0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $writtenScratch)
            $script:TempDepth=$baseDepth
            Emit-IRSaveResult -Instruction $Instruction
            return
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
            Emit-Win64CallIat -TargetRva ([UInt32]0x30B0) -StackArguments @(
                @{ Kind = 'Immediate'; Value = 0 }
            ) # ReadFile; Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failRead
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
            Emit-Win64CallIat -TargetRva ([UInt32]0x30B0) -StackArguments @(
                @{ Kind = 'Immediate'; Value = 0 }
            ) # ReadFile; Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failRead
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
            Emit-Win64CallIat -TargetRva ([UInt32]0x30F0) -StackArguments @(
                @{ Kind = 'Immediate'; Value = -2147483648 },
                @{ Kind = 'Immediate'; Value = -2147483648 },
                @{ Kind = 'Immediate'; Value = 320 },
                @{ Kind = 'Immediate'; Value = 240 },
                @{ Kind = 'Immediate'; Value = 0 },
                @{ Kind = 'Immediate'; Value = 0 },
                @{ Kind = 'FrameQword'; SlotPosition = $instanceSlot },
                @{ Kind = 'Immediate'; Value = 0 }
            ) # CreateWindowExA; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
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
        default { throw "Unsupported verified IR runtime builtin '$($Instruction.Metadata.Builtin)' ." }
    }
    $script:TempDepth = $baseDepth
    Emit-IRSaveResult -Instruction $Instruction
}
function Emit-IRCall {
 param([object]$Instruction,[bool]$Sret=$false)
 $callee=[string]$Instruction.Metadata.Callee
 if([bool]$Instruction.Metadata.Intrinsic){throw "IR intrinsic call '$callee' is not in the current native IR selector contract."}
 if(-not $script:Functions.ContainsKey($callee)){throw "IR call target '$callee' is not in the self-contained module."}
 $base=[int]$script:TempDepth;$argBase=Get-TempSlotPosition -Depth $base
 $argCount=@($Instruction.Operands).Count;$shift=if($Sret){1}else{0};$total=$argCount+$shift
 if($total -gt 16){throw "IR call '$callee' exceeds 16 Win64 integer argument slots."}
 $script:TempDepth=$base+$total
 if($Sret){Emit-LeaRaxFrame -SlotPosition (Get-IRSlotPosition -Value $Instruction);Emit-StoreRaxFrame -SlotPosition $argBase}
 for($i=0;$i -lt $argCount;$i++){
  $arg=$Instruction.Operands[$i];$slot=Get-TempSlotPosition -Depth ($base+$shift+$i)
  if((Test-StructType -Type ([string]$arg.Type)) -or (Test-IRFatValueType -Type ([string]$arg.Type))){Emit-LeaRaxFrame -SlotPosition (Get-IRSlotPosition -Value $arg)}
  else{Emit-IRLoadValueRax -Value $arg}
  Emit-StoreRaxFrame -SlotPosition $slot
 }
 $stackCount=[Math]::Max(0,$total-4);$callFrame=Align-Up -Value (0x20+($stackCount*8)) -Alignment 0x10
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x81,0xEC));Emit-I32 -Value $callFrame
 for($i=0;$i -lt $total;$i++){
  Emit-LoadRaxFrame -SlotPosition (Get-TempSlotPosition -Depth ($base+$i))
  if($i -lt 4){
   switch($i){0{Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC1))}1{Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2))}2{Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC0))}3{Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC1))}}
  }else{Emit-StackArgumentRax -Offset (0x20+(($i-4)*8))}
 }
 Emit-CallFunction -Name $callee
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x81,0xC4));Emit-I32 -Value $callFrame
 $script:TempDepth=$base
 if(-not $Sret){Emit-IRSaveResult -Instruction $Instruction}
}
function Emit-IRPhiCopies {
 param([string]$SourceLabel,[string]$TargetLabel)
 if(-not $script:IRCurrentBlockMap.ContainsKey($TargetLabel)){throw "IR phi target '$TargetLabel' is not a block."}
 $target=$script:IRCurrentBlockMap[$TargetLabel]
 foreach($phi in @($target.Instructions|Where-Object{$_.Op -ceq 'Phi'})){
  $incoming=@($phi.Metadata.IncomingBlocks);$values=@($phi.Operands);$match=-1
  for($i=0;$i -lt $incoming.Count;$i++){if([string]$incoming[$i] -ceq $SourceLabel){$match=$i;break}}
  if($match -lt 0 -or $match -ge $values.Count){throw "IR Phi $($phi.Result) has no input for edge $SourceLabel -> $TargetLabel."}
  $source=$values[$match];$destSlot=Get-IRSlotPosition -Value $phi;$sourceSlot=Get-IRSlotPosition -Value $source
  if(Test-StructType -Type ([string]$phi.Type)){
   $base=[int]$script:TempDepth;$dst=Get-TempSlotPosition -Depth $base;$src=Get-TempSlotPosition -Depth ($base+1);$script:TempDepth=$base+2
   Emit-LeaRaxFrame -SlotPosition $destSlot;Emit-StoreRaxFrame -SlotPosition $dst
   Emit-LeaRaxFrame -SlotPosition $sourceSlot;Emit-StoreRaxFrame -SlotPosition $src
   Emit-IRCopyMemory -DestinationTemp $dst -SourceTemp $src -Size (Get-IRTypeSize -Type ([string]$phi.Type))
   $script:TempDepth=$base
  }elseif(Test-IRFatValueType -Type ([string]$phi.Type)){
   Emit-LoadRaxFrame -SlotPosition $sourceSlot;Emit-StoreRaxFrame -SlotPosition $destSlot
   Emit-LoadEdxFrame -SlotPosition ($sourceSlot+8);Emit-StoreEdxFrame -SlotPosition ($destSlot+8)
  }else{
   Emit-LoadRaxFrame -SlotPosition $sourceSlot;Emit-StoreRaxFrame -SlotPosition $destSlot
  }
 }
}
function Emit-IRReturn {
 param([object]$Terminator,[bool]$Entry)
 if($Entry){
  Emit-Bytes -Bytes ([byte[]]@(0x31,0xC9,0x48,0x83,0xEC,0x20));Emit-CallIat -TargetRva ([UInt32]0x3080);Emit-Bytes -Bytes ([byte[]]@(0xCC));return
 }
 $type=[string]$script:IRCurrentFunction.ReturnType;$value=$Terminator.Operand
 if($type -cne 'Void'){
  if($null -eq $value){throw "IR function $($script:IRCurrentFunction.Name) returns $type without a value."}
  if(Test-StructType -Type $type){
   $base=[int]$script:TempDepth;$dst=Get-TempSlotPosition -Depth $base;$src=Get-TempSlotPosition -Depth ($base+1);$script:TempDepth=$base+2
   Emit-LoadRaxFrame -SlotPosition 0x80;Emit-StoreRaxFrame -SlotPosition $dst
   Emit-LeaRaxFrame -SlotPosition (Get-IRSlotPosition -Value $value);Emit-StoreRaxFrame -SlotPosition $src
   Emit-IRCopyMemory -DestinationTemp $dst -SourceTemp $src -Size (Get-IRTypeSize -Type $type)
   $script:TempDepth=$base
  }elseif(Test-SliceType -Type $type){
   $src=Get-IRSlotPosition -Value $value
   Emit-LoadRaxFrame -SlotPosition 0x80
   Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC2))
   Emit-LoadRaxFrame -SlotPosition $src;Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0x02))
   Emit-LoadEaxFrame -SlotPosition ($src+8);Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0x42,0x08))
  }elseif(Test-IRFatValueType -Type $type){
   $src=Get-IRSlotPosition -Value $value;Emit-LoadRaxFrame -SlotPosition $src;Emit-LoadEdxFrame -SlotPosition ($src+8)
  }else{Emit-IRLoadValueRax -Value $value}
 }
 Emit-Epilogue
}
function Emit-IRStringConcat {
 param([object]$Instruction)
 $ops=@($Instruction.Operands);if($ops.Count -ne 2){throw 'IR StringConcat requires two operands.'}
 $base=[int]$script:TempDepth
 $leftPtr=Get-TempSlotPosition -Depth $base;$leftLen=Get-TempSlotPosition -Depth ($base+1)
 $rightPtr=Get-TempSlotPosition -Depth ($base+2);$rightLen=Get-TempSlotPosition -Depth ($base+3)
 $totalLen=Get-TempSlotPosition -Depth ($base+4);$allocSize=Get-TempSlotPosition -Depth ($base+5)
 $script:TempDepth=$base+6
 Emit-IRLoadDescriptor -Value $ops[0];Emit-StoreRaxFrame -SlotPosition $leftPtr;Emit-StoreEdxFrame -SlotPosition $leftLen
 Emit-IRLoadDescriptor -Value $ops[1];Emit-StoreRaxFrame -SlotPosition $rightPtr;Emit-StoreEdxFrame -SlotPosition $rightLen
 Emit-LoadEaxFrame -SlotPosition $leftLen
 Emit-Bytes -Bytes ([byte[]]@(0x03,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition $rightLen)
 Emit-JumpConditional -ConditionCode 0x82 -Label '__runtime_fail'
 Emit-StoreEaxFrame -SlotPosition $totalLen
 Emit-Bytes -Bytes ([byte[]]@(0x3D));Emit-I32 -Value 0x00100000;Emit-JumpConditional -ConditionCode 0x87 -Label '__runtime_fail'
 Emit-Bytes -Bytes ([byte[]]@(0x83,0xC0,0x01));Emit-JumpConditional -ConditionCode 0x82 -Label '__runtime_fail'
 Emit-StoreRaxFrame -SlotPosition $allocSize
 Emit-HeapBufferAllocation -ByteCountSlot $allocSize
 $dest=Get-TempSlotPosition -Depth ($base+6);Emit-StoreRaxFrame -SlotPosition $dest
 Emit-LoadRcxFrame -SlotPosition $dest;Emit-LoadRdxFrame -SlotPosition $leftPtr
 Emit-LoadEaxFrame -SlotPosition $leftLen;Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC0));Emit-Win64CallIat -TargetRva ([UInt32]0x3198)
 Emit-LoadRaxFrame -SlotPosition $dest;Emit-LoadEdxFrame -SlotPosition $leftLen
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xD2,0x48,0x01,0xC2,0x48,0x89,0xD1))
 Emit-LoadRdxFrame -SlotPosition $rightPtr;Emit-LoadEaxFrame -SlotPosition $rightLen
 Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC0));Emit-Win64CallIat -TargetRva ([UInt32]0x3198)
 Emit-LoadRaxFrame -SlotPosition $dest;Emit-LoadEdxFrame -SlotPosition $totalLen
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xD2,0x48,0x01,0xD0,0xC6,0x00,0x00))
 Emit-LoadRaxFrame -SlotPosition $dest;Emit-LoadEdxFrame -SlotPosition $totalLen
 Emit-IRSaveResult -Instruction $Instruction
 $script:TempDepth=$base
}
function Emit-IRStringRangeCheck {
 param([object]$Instruction)
 $ops=@($Instruction.Operands);if($ops.Count -ne 3){throw 'IR StringRangeCheck requires string, start and length.'}
 $base=[int]$script:TempDepth;$len=Get-TempSlotPosition -Depth $base;$start=Get-TempSlotPosition -Depth ($base+1);$count=Get-TempSlotPosition -Depth ($base+2)
 $script:TempDepth=$base+3
 Emit-IRLoadDescriptor -Value $ops[0];Emit-StoreEdxFrame -SlotPosition $len
 Emit-IRLoadCheckedIndex32 -Value $ops[1];Emit-StoreEaxFrame -SlotPosition $start
 Emit-IRLoadCheckedIndex32 -Value $ops[2];Emit-StoreEaxFrame -SlotPosition $count
 Emit-LoadEaxFrame -SlotPosition $start
 Emit-Bytes -Bytes ([byte[]]@(0x03,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition $count)
 Emit-JumpConditional -ConditionCode 0x82 -Label '__runtime_fail'
 Emit-Bytes -Bytes ([byte[]]@(0x3B,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition $len)
 Emit-JumpConditional -ConditionCode 0x87 -Label '__runtime_fail'
 $script:TempDepth=$base
}
function Emit-IRSubstring {
 param([object]$Instruction)
 $ops=@($Instruction.Operands);if($ops.Count -ne 3){throw 'IR Substring requires string, start and length.'}
 $base=[int]$script:TempDepth
 $srcPtr=Get-TempSlotPosition -Depth $base;$srcLen=Get-TempSlotPosition -Depth ($base+1)
 $start=Get-TempSlotPosition -Depth ($base+2);$count=Get-TempSlotPosition -Depth ($base+3)
 $size=Get-TempSlotPosition -Depth ($base+4);$dest=Get-TempSlotPosition -Depth ($base+5)
 $script:TempDepth=$base+6
 Emit-IRLoadDescriptor -Value $ops[0];Emit-StoreRaxFrame -SlotPosition $srcPtr;Emit-StoreEdxFrame -SlotPosition $srcLen
 Emit-IRLoadCheckedIndex32 -Value $ops[1];Emit-StoreEaxFrame -SlotPosition $start
 Emit-IRLoadCheckedIndex32 -Value $ops[2];Emit-StoreEaxFrame -SlotPosition $count
 Emit-LoadEaxFrame -SlotPosition $count
 Emit-Bytes -Bytes ([byte[]]@(0x83,0xC0,0x01));Emit-JumpConditional -ConditionCode 0x82 -Label '__runtime_fail'
 Emit-StoreRaxFrame -SlotPosition $size
 Emit-HeapBufferAllocation -ByteCountSlot $size
 Emit-StoreRaxFrame -SlotPosition $dest
 Emit-LoadRaxFrame -SlotPosition $srcPtr;Emit-LoadEdxFrame -SlotPosition $start
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xD2,0x48,0x01,0xC2,0x48,0x89,0xD2))
 Emit-LoadRcxFrame -SlotPosition $dest;Emit-LoadEaxFrame -SlotPosition $count
 Emit-Bytes -Bytes ([byte[]]@(0x41,0x89,0xC0));Emit-Win64CallIat -TargetRva ([UInt32]0x3198)
 Emit-LoadRaxFrame -SlotPosition $dest;Emit-LoadEdxFrame -SlotPosition $count
 Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xD2,0x48,0x01,0xD0,0xC6,0x00,0x00))
 Emit-LoadRaxFrame -SlotPosition $dest;Emit-LoadEdxFrame -SlotPosition $count
 Emit-IRSaveResult -Instruction $Instruction
 $script:TempDepth=$base
}
function Emit-IRStringIndex {
 param([object]$Instruction)
 $ops=@($Instruction.Operands);if($ops.Count -ne 2){throw 'IR StringIndex requires string and index.'}
 $base=[int]$script:TempDepth
 $ptr=Get-TempSlotPosition -Depth $base;$length=Get-TempSlotPosition -Depth ($base+1);$index=Get-TempSlotPosition -Depth ($base+2)
 $script:TempDepth=$base+3
 Emit-IRLoadDescriptor -Value $ops[0];Emit-StoreRaxFrame -SlotPosition $ptr;Emit-StoreEdxFrame -SlotPosition $length
 Emit-IRLoadCheckedIndex32 -Value $ops[1];Emit-StoreEaxFrame -SlotPosition $index
 Emit-LoadEaxFrame -SlotPosition $index
 Emit-Bytes -Bytes ([byte[]]@(0x3B,0x85));Emit-I32 -Value (Get-FrameDisp -SlotPosition $length)
 Emit-JumpConditional -ConditionCode 0x83 -Label '__runtime_fail'
 Emit-LoadEaxFrame -SlotPosition $index;Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xC0))
 Emit-LoadRdxFrame -SlotPosition $ptr;Emit-Bytes -Bytes ([byte[]]@(0x48,0x01,0xD0,0x0F,0xB6,0x00))
 Emit-IRSaveResult -Instruction $Instruction
 $script:TempDepth=$base
}
function Emit-IRInstruction {
 param([object]$Instruction)
 switch([string]$Instruction.Op){
  'Const' {Emit-IRConst -Instruction $Instruction}
  'Param' {Emit-IRParam -Instruction $Instruction}
  'Alloca' {}
  'Load' {
   $base=[int]$script:TempDepth;$addr=Get-TempSlotPosition -Depth $base;$script:TempDepth=$base+1
   Emit-IRAddressRax -Value $Instruction.Operands[0];Emit-StoreRaxFrame -SlotPosition $addr
   Emit-IRLoadFromAddress -Instruction $Instruction -AddressTemp $addr
   $script:TempDepth=$base
  }
  'Store' {Emit-IRStoreInstruction -Instruction $Instruction}
  {$_ -in @('Add','Subtract','Multiply','Divide')} {Emit-IRBinary -Instruction $Instruction}
  'Compare' {Emit-IRCompare -Instruction $Instruction}
  'CheckedCast' {Emit-IRCast -Instruction $Instruction}
  'TruncCast' {Emit-IRCast -Instruction $Instruction}
  'ToBoolean' {Emit-IRLoadValueRax -Value $Instruction.Operands[0];Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0,0x0F,0x95,0xC0,0x0F,0xB6,0xC0));Emit-IRSaveResult -Instruction $Instruction}
  'Not' {Emit-IRLoadValueRax -Value $Instruction.Operands[0];Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0,0x0F,0x94,0xC0,0x0F,0xB6,0xC0));Emit-IRSaveResult -Instruction $Instruction}
  'Negate' {Emit-IRLoadValueRax -Value $Instruction.Operands[0];if((Get-IRTypeSize -Type ([string]$Instruction.Type)) -eq 8){Emit-Bytes -Bytes ([byte[]]@(0x48,0xF7,0xD8))}else{Emit-Bytes -Bytes ([byte[]]@(0xF7,0xD8))};Emit-IRSaveResult -Instruction $Instruction}
  'FieldAddr' {Emit-IRAddressInstruction -Instruction $Instruction}
  'IndexAddr' {Emit-IRAddressInstruction -Instruction $Instruction}
  'NullCheck' {Emit-IRLoadValueRax -Value $Instruction.Operands[0];Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0));Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'}
  'BoundsCheck' {Emit-IRBoundsCheck -Instruction $Instruction}
  'ArrayAlloc' {Emit-IRArrayAlloc -Instruction $Instruction}
  'SliceMake' {Emit-IRSliceMake -Instruction $Instruction}
  'Len' {Emit-IRLoadDescriptor -Value $Instruction.Operands[0];Emit-Bytes -Bytes ([byte[]]@(0x89,0xD0));Emit-IRSaveResult -Instruction $Instruction}
  'AggregateInit' {Emit-IRAggregateInit -Instruction $Instruction}
  'StringConcat' {Emit-IRStringConcat -Instruction $Instruction}
  'StringRangeCheck' {Emit-IRStringRangeCheck -Instruction $Instruction}
  'Substring' {Emit-IRSubstring -Instruction $Instruction}
  'StringIndex' {Emit-IRStringIndex -Instruction $Instruction}
  'RuntimeBuiltin' {Emit-IRBuiltinCall -Instruction $Instruction}
  'CallDirect' {Emit-IRCall -Instruction $Instruction}
  'CallSRet' {Emit-IRCall -Instruction $Instruction -Sret $true}
  'Print' {if([string]$Instruction.Metadata.ValueType -ceq 'String'){Emit-IRPrintString -Value $Instruction.Operands[0]}else{Emit-IRPrintInteger -Value $Instruction.Operands[0]}}
  'Phi' {}
  default {throw "AST-free IR selector does not support opcode '$($Instruction.Op)'."}
 }
}
function Emit-IRFunctionFromInstructions {
 param([object]$Function,[string]$Prefix,[bool]$Entry=$false)
 $script:IRCurrentFunction=$Function
 $script:IRTempSpillCount=@($Function.RegisterSlots|Where-Object{$_.StorageClass -ceq 'Spill'}).Count
 $script:IRCurrentDefinitions=@{};$script:IRCurrentRegisterSlots=@{};$script:IRCurrentLocalSlots=@{};$script:IRCurrentBlockMap=@{}
 foreach($slot in @($Function.RegisterSlots)){$script:IRCurrentRegisterSlots[[string]$slot.Id]=$slot}
 foreach($local in @($Function.LocalSlots)){$script:IRCurrentLocalSlots[[string]$local.Slot]=$local}
 foreach($block in @($Function.BasicBlocks)){
  $script:IRCurrentBlockMap[[string]$block.Label]=$block
  foreach($instruction in @($block.Instructions)){if($null -ne $instruction.Result){$script:IRCurrentDefinitions[[string]$instruction.Result]=$instruction}}
 }
 $labels=@{}
 foreach($block in @($Function.BasicBlocks)){
  if([string]$block.Label -ceq 'entry'){$labels[$block.Label]=if($Entry){'__entry'}else{$script:Functions[$Function.Name].Label}}
  else{$labels[$block.Label]=('{0}_{1}' -f $Prefix,$block.Label)}
 }
 foreach($block in @($Function.BasicBlocks)){
  if([string]$block.Label -cne 'entry'){Mark-CodeLabel -Label $labels[$block.Label]}
  $script:TempDepth=0
  foreach($instruction in @($block.Instructions)){Emit-IRInstruction -Instruction $instruction}
  $term=$block.Terminator
  switch([string]$term.Op){
   'Br' {Emit-IRPhiCopies -SourceLabel ([string]$block.Label) -TargetLabel ([string]$term.Target);Emit-Jump -Label $labels[[string]$term.Target]}
   'CondBr' {
    $falseMove=New-UniqueLabel -Prefix 'ir_cond_false'
    Emit-IRLoadValueRax -Value $term.Condition
    Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $falseMove
    Emit-IRPhiCopies -SourceLabel ([string]$block.Label) -TargetLabel ([string]$term.TrueTarget)
    Emit-Jump -Label $labels[[string]$term.TrueTarget]
    Mark-CodeLabel -Label $falseMove
    Emit-IRPhiCopies -SourceLabel ([string]$block.Label) -TargetLabel ([string]$term.FalseTarget)
    Emit-Jump -Label $labels[[string]$term.FalseTarget]
   }
   'Ret' {Emit-IRReturn -Terminator $term -Entry $Entry}
   default {throw "AST-free IR selector received unknown terminator '$($term.Op)'."}
  }
 }
}
function New-IRNativeContext {
 param([object]$Function)
 $slotEnd=0
 foreach($local in @($Function.LocalSlots)){$slotEnd=[Math]::Max($slotEnd,([int]$local.Slot+[int]$local.Units))}
 $frame=[int]$Function.FrameSize;$scratch=[int]($frame-0x1010)
 $temps=[int](($scratch-0x80-($slotEnd*16))/16)
 if($temps -lt 1 -or (($scratch-0x80-($slotEnd*16))%16) -ne 0){throw "IR function $($Function.Name) has an impossible scratch/frame layout."}
 return [pscustomobject]@{Name=[string]$Function.Name;FrameSize=$frame;SlotCount=$slotEnd;TempSlots=$temps;ScratchPosition=$scratch}
}
function Emit-IRModuleFromInstructions {
 param([object]$Module)
 $entry=@($Module.Functions|Where-Object{[bool]$_.IsEntry}|Select-Object -First 1)
 if($entry.Count -ne 1){throw 'AST-free IR module needs exactly one entry FunctionIR.'}
 $script:MainContext=New-IRNativeContext -Function $entry[0]
 $script:Functions=[System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
 foreach($function in @($Module.Functions|Where-Object{-not [bool]$_.IsEntry}|Sort-Object Index)){
  $label=('__ir_fn_{0}_{1}' -f $function.Index,$function.Name)
  $context=New-IRNativeContext -Function $function
  $script:Functions.Add([string]$function.Name,[pscustomobject]@{Name=$function.Name;Label=$label;Index=$function.Index;Context=$context;Parameters=$function.Parameters;ReturnType=$function.ReturnType})
 }
 $script:Modules=[System.Collections.Generic.List[object]]::new();$script:Modules.Add([pscustomobject]@{Path=$CompileIRJsonPath})
 $script:DataItems=[System.Collections.Generic.List[object]]::new();$script:DataMap=[System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
 $script:IRDataByPool=[System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
 $script:IRRuntimeImportByName=[System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
 foreach($runtimeImport in @($Module.RuntimeImports)){$script:IRRuntimeImportByName.Add([string]$runtimeImport.Name,$runtimeImport)}
 $script:DataLength=8
 foreach($entryData in @($Module.ReadOnlyData)){
  $bytes=[byte[]]@($entryData.Bytes|ForEach-Object{[byte]$_})
  $item=[pscustomobject]@{Value=[string]$entryData.Value;PoolId=[string]$entryData.PoolId;Offset=[int]$script:DataLength;Bytes=$bytes}
  $script:IRDataByPool.Add([string]$item.PoolId,$item)
  $script:DataItems.Add($item)
  if(-not $script:DataMap.ContainsKey([string]$item.Value)){$script:DataMap.Add([string]$item.Value,$item)}
  $script:DataLength += $bytes.Length
 }
 $script:ActiveContext=$script:MainContext
 Mark-CodeLabel -Label '__entry'
 Emit-Prologue -Context $script:MainContext
 Emit-IRFunctionFromInstructions -Function $entry[0] -Prefix '__ir_entry' -Entry $true
 Mark-CodeLabel -Label '__runtime_fail'
 Emit-Bytes -Bytes ([byte[]]@(0xB9,0x01,0x00,0x00,0x00,0x48,0x83,0xEC,0x20));Emit-CallIat -TargetRva ([UInt32]0x3080);Emit-Bytes -Bytes ([byte[]]@(0xCC))
 foreach($function in @($Module.Functions|Where-Object{-not [bool]$_.IsEntry}|Sort-Object Index)){
  $descriptor=$script:Functions[[string]$function.Name]
  Mark-CodeLabel -Label $descriptor.Label
  $script:ActiveContext=$descriptor.Context
  $script:TempDepth=0
  Emit-Prologue -Context $descriptor.Context -Function $function
  Emit-IRFunctionFromInstructions -Function $function -Prefix ("__ir_fn_{0}" -f $function.Index) -Entry $false
 }
}
if(-not [string]::IsNullOrWhiteSpace($VerifyIRJsonPath)){
 if([string]::IsNullOrWhiteSpace($Output)){throw '-Output is required with -VerifyIRJsonPath.'};$injectOut=[System.IO.Path]::GetFullPath($Output)
 if(Test-Path -LiteralPath $injectOut){throw "IR injection requires a fresh output path; refusing to overwrite $injectOut."}
 if(-not (Test-Path -LiteralPath $VerifyIRJsonPath -PathType Leaf)){throw "IR JSON not found: $VerifyIRJsonPath"}
 $injected=Get-Content -LiteralPath $VerifyIRJsonPath -Raw -Encoding UTF8|ConvertFrom-Json
 foreach($st in @($injected.Structs)){$fieldMap=[System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal);$ordered=[System.Collections.Generic.List[object]]::new();foreach($field in @($st.Fields)){$f0=[pscustomobject]@{Name=[string]$field.Name;Type=[string]$field.Type;Offset=[int]$field.Offset;Size=[int]$field.Size;Alignment=1};$fieldMap.Add($f0.Name,$f0);$ordered.Add($f0)};$script:StructTypes.Add([string]$st.Name,[pscustomobject]@{Name=[string]$st.Name;Fields=$fieldMap;OrderedFields=$ordered;Size=[int]$st.Size;Alignment=[int]$st.Alignment;State='Complete'})}
 $null=Verify-SharnouIR -Module $injected
 if(Test-Path -LiteralPath $injectOut){throw 'IR verification created an executable unexpectedly.'}
 Write-Host 'SharnouIR injection verification: PASS; code generation and PE linking were not entered.';return
}
$script:IRCompileMode=$false
if(-not [string]::IsNullOrWhiteSpace($CompileIRJsonPath)){
 if(-not [string]::IsNullOrWhiteSpace($Source)){throw '-Source must not be provided with -CompileIRJsonPath; IR JSON is the only input.'}
 if([string]::IsNullOrWhiteSpace($OutputExe)){throw '-OutputExe is required with -CompileIRJsonPath.'}
 if(-not [Environment]::Is64BitOperatingSystem){throw 'The Sharnou compiler emits AMD64 PE32+ and requires 64-bit Windows.'}
 if(-not (Test-Path -LiteralPath $CompileIRJsonPath -PathType Leaf)){throw "IR JSON not found: $CompileIRJsonPath"}
 $irFullPath=[System.IO.Path]::GetFullPath($CompileIRJsonPath)
 $outputFullPath=[System.IO.Path]::GetFullPath($OutputExe)
 if([string]::Equals($irFullPath,$outputFullPath,[System.StringComparison]::OrdinalIgnoreCase)){throw 'The output executable must not overwrite the input IR JSON.'}
 if(Test-Path -LiteralPath $outputFullPath){Remove-Item -LiteralPath $outputFullPath -Force}
 try{
  $script:SharnouIR=Get-Content -LiteralPath $irFullPath -Raw -Encoding UTF8|ConvertFrom-Json
  if([string]$script:SharnouIR.IRKind -cne 'ModuleIR' -or [string]$script:SharnouIR.Schema -cne 'SharnouIR.v2'){throw 'CompileIRJsonPath requires a SharnouIR.v2 ModuleIR JSON document.'}
  if([string]$script:SharnouIR.Target.Architecture -cne 'AMD64' -or [string]$script:SharnouIR.Target.ObjectFormat -cne 'PE32+'){throw 'CompileIRJsonPath only accepts AMD64 Windows PE32+ IR.'}
  foreach($st in @($script:SharnouIR.StructLayouts)){
   $fieldMap=[System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
   $ordered=[System.Collections.Generic.List[object]]::new()
   foreach($field in @($st.Fields)){
    $f0=[pscustomobject]@{Name=[string]$field.Name;Type=[string]$field.Type;Offset=[int]$field.Offset;Size=[int]$field.Size;Alignment=[int]$field.Alignment}
    if($fieldMap.ContainsKey($f0.Name)){throw "Duplicate field $($f0.Name) in struct $($st.Name)."}
    $fieldMap.Add($f0.Name,$f0);$ordered.Add($f0)
   }
   if($script:StructTypes.ContainsKey([string]$st.Name)){throw "Duplicate struct layout $($st.Name)."}
   $script:StructTypes.Add([string]$st.Name,[pscustomobject]@{Name=[string]$st.Name;Fields=$fieldMap;OrderedFields=$ordered;Size=[int]$st.Size;Alignment=[int]$st.Alignment;State='Complete'})
  }
  $null=Verify-SharnouIR -Module $script:SharnouIR
 }catch{
  if(Test-Path -LiteralPath $outputFullPath){Remove-Item -LiteralPath $outputFullPath -Force -ErrorAction SilentlyContinue}
  throw ("CompileIRJsonPath rejected input before PE emission: " + $_.Exception.Message)
 }
 $script:IRCompileMode=$true
 $script:SourceDisplay=$irFullPath
 Write-Host ("SharnouIR.v2 verified for AST-free native codegen: {0}" -f $irFullPath)
}else{
if([string]::IsNullOrWhiteSpace($Source) -or [string]::IsNullOrWhiteSpace($Output)){throw 'Both -Source and -Output are required.'}

if (-not [Environment]::Is64BitOperatingSystem) { throw 'The Sharnou compiler emits x64 PE32+ executables and requires 64-bit Windows.' }
$sourceItem = Get-Item -LiteralPath $Source -ErrorAction Stop
if ($sourceItem.PSIsContainer) { throw "Source path is not a file: $Source" }
$sourceFullPath = $sourceItem.FullName; $outputFullPath = [System.IO.Path]::GetFullPath($Output)
if ([string]::Equals($sourceFullPath, $outputFullPath, [System.StringComparison]::OrdinalIgnoreCase)) { throw 'The output path must not overwrite the source file.' }
if (Test-Path -LiteralPath $outputFullPath) { Remove-Item -LiteralPath $outputFullPath -Force }

$script:ScopeBorrowStack = [System.Collections.Generic.List[object]]::new()
$script:StructTypes = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$script:Functions = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$script:Builtins = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$builtinDefinitions = @(
    [pscustomobject]@{ Name = 'sh_abi_nonvolatile_probe'; Builtin = 'AbiNonvolatileProbe'; ParameterTypes = @(); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_string_length'; Builtin = 'StringLength'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'command_line'; Builtin = 'CommandLine'; ParameterTypes = @(); ReturnType = 'String' },
    [pscustomobject]@{ Name = 'read_file'; Builtin = 'ReadFile'; ParameterTypes = @('String'); ReturnType = 'String' },
    [pscustomobject]@{ Name = 'write_file'; Builtin = 'WriteFile'; ParameterTypes = @('String','String'); ReturnType = 'Integer' },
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
    [pscustomobject]@{ Name = 'sh_d3d11_render_demo'; Builtin = 'D3D11RenderDemo'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' }
)
foreach ($definition in $builtinDefinitions) { $script:Builtins.Add($definition.Name, $definition) }
$script:Modules = [System.Collections.Generic.List[object]]::new()
$script:ModuleMap = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
$script:FunctionIndex = 0
$script:SourceDisplay = $sourceFullPath
$rootModule = Load-Module -Path $sourceFullPath -IsRoot $true
for($mi=$script:Modules.Count-1;$mi -ge 0;$mi--){$script:SourceDisplay=$script:Modules[$mi].Path;Collect-StructDeclarations -Module $script:Modules[$mi]}
foreach ($module in $script:Modules) { $script:SourceDisplay = $module.Path; Collect-FunctionHeaders -Module $module }

$script:MainStatements = [System.Collections.Generic.List[object]]::new()
$script:MainContext = [pscustomobject]@{ Name = '__entry'; SlotCount = 0; TempSlots = 0; ScratchPosition = 0; FrameSize = 0; Statements = $script:MainStatements }
$script:Scopes = [System.Collections.Generic.List[object]]::new(); Push-Scope
$script:ActiveContext = $script:MainContext; $script:CurrentFunction = $null; $script:BlockDepth = 0; $script:LoopDepth = 0
foreach ($module in $script:Modules) { Parse-Module -Module $module }

Set-FrameSize -Context $script:MainContext -NodeCount (Get-StatementsNodeCount -Statements $script:MainStatements.ToArray())
foreach ($functionObject in $script:Functions.Values) {
    if ($null -eq $functionObject.Context) { throw "Function '$($functionObject.Name)' was declared but not parsed." }
    Set-FrameSize -Context $functionObject.Context -NodeCount (Get-StatementsNodeCount -Statements $functionObject.BodyStatements -ReturnExpression $functionObject.ReturnExpression)
}


try {
 $script:SharnouIR=ConvertTo-SharnouIR
 $null=Verify-SharnouIR -Module $script:SharnouIR
} catch {
 Write-Host ("SharnouIR construction/verifier stack: " + [string]$_.ScriptStackTrace)
 throw
}
if(-not [string]::IsNullOrWhiteSpace($EmitIRPath)){
 $irDir=[System.IO.Path]::GetDirectoryName([System.IO.Path]::GetFullPath($EmitIRPath));if(-not [string]::IsNullOrEmpty($irDir)){[System.IO.Directory]::CreateDirectory($irDir)|Out-Null}
 $irJson=(Get-IRDump -Module $script:SharnouIR)|ConvertTo-Json -Depth 80
 [System.IO.File]::WriteAllText([System.IO.Path]::GetFullPath($EmitIRPath),$irJson,[System.Text.UTF8Encoding]::new($false))
 Write-Host ("SharnouIR.v2 verified: functions={0}; blocks={1}; dump={2}" -f $script:SharnouIR.Functions.Count,(@($script:SharnouIR.Functions|ForEach-Object{$_.Blocks.Count}|Measure-Object -Sum).Sum),[System.IO.Path]::GetFullPath($EmitIRPath))
}


 $script:IRCompileMode=$true
 $script:SourceDisplay=$sourceFullPath
}
$script:Code = [System.Collections.Generic.List[byte]]::new()
$script:CodeFixups = [System.Collections.Generic.List[object]]::new()
$script:CodeLabels = [System.Collections.Generic.Dictionary[string, int]]::new([System.StringComparer]::Ordinal)
$script:DataItems = [System.Collections.Generic.List[object]]::new()
$script:DataMap = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$script:DataLength = 8 # reserved absolute entry-point anchor, patched by the base-relocation directory
$script:UniqueLabel = 0
$script:EmitLoopStack = [System.Collections.Generic.List[object]]::new()
$script:ActiveFunctionEpilogueLabel = ''

try{Emit-IRModuleFromInstructions -Module $script:SharnouIR}
catch{Write-Host ("Verified SharnouIR native selector stack: "+[string]$_.ScriptStackTrace);throw}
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
$idata = [byte[]]::new(0x800)
# Keep the eight 20-byte IMAGE_IMPORT_DESCRIPTOR rows and null terminator above 0x700.
# The fixed IAT slots occupy 0x70..0x178, so descriptor storage must not overlap them.
$descriptorBase = 0x700
$importDirectorySize = 0xC8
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
    [pscustomobject]@{ Descriptor = 0xA0; Lookup = 0x620; Iat = 0x178; Dll = 'KERNEL32.dll'; Names = @('GetProcessHeap', 'HeapAlloc', 'HeapFree', 'GetCommandLineA', 'RtlMoveMemory', 'lstrlenA') }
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
$script:StdLibIatOffsets = @{
    'GetStdHandle' = [UInt32]0x70; 'WriteFile' = [UInt32]0x78; 'ExitProcess' = [UInt32]0x80; 'wsprintfA' = [UInt32]0x90
    'CreateFileA' = [UInt32]0xA0; 'GetFileSizeEx' = [UInt32]0xA8; 'ReadFile' = [UInt32]0xB0; 'CloseHandle' = [UInt32]0xB8
    'GetModuleHandleA' = [UInt32]0xC0; 'CreateThread' = [UInt32]0xC8; 'WaitForSingleObject' = [UInt32]0xD0; 'CreateMutexA' = [UInt32]0xD8
    'ReleaseMutex' = [UInt32]0xE0; 'CreateWindowExA' = [UInt32]0xF0; 'ShowWindow' = [UInt32]0xF8; 'UpdateWindow' = [UInt32]0x100
    'PeekMessageA' = [UInt32]0x108; 'TranslateMessage' = [UInt32]0x110; 'DispatchMessageA' = [UInt32]0x118; 'DestroyWindow' = [UInt32]0x120
    'D3D11CreateDeviceAndSwapChain' = [UInt32]0x130; 'CreateDXGIFactory' = [UInt32]0x140
    'QueryPerformanceCounter' = [UInt32]0x150; 'QueryPerformanceFrequency' = [UInt32]0x158; 'IsWindow' = [UInt32]0x168
    'GetProcessHeap' = [UInt32]0x178; 'HeapAlloc' = [UInt32]0x180; 'HeapFree' = [UInt32]0x188
    'GetCommandLineA' = [UInt32]0x190; 'RtlMoveMemory' = [UInt32]0x198; 'lstrlenA' = [UInt32]0x1A0
}

# One DIR64 relocation patches the absolute image-base + entry-point pointer at the dynamic .rdata RVA.
$reloc = [byte[]]::new(0x200)
Set-U32 -Buffer $reloc -Offset 0 -Value $dataRva; Set-U32 -Buffer $reloc -Offset 4 -Value 12; Set-U16 -Buffer $reloc -Offset 8 -Value 0xA000; Set-U16 -Buffer $reloc -Offset 10 -Value 0
if ($idata.Length -gt $idataVirtualSpan) { throw 'Generated .idata section exceeds its reserved virtual span.' }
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
Set-U32 -Buffer $image -Offset ($opt + 208) -Value ([UInt32]([long]$idataRva + 0x70)); Set-U32 -Buffer $image -Offset ($opt + 212) -Value 0x140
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
Write-Host 'Sections: .text, .rdata, .idata, .reloc, .pdata, .xdata; imports: KERNEL32.dll, USER32.dll, D3D11.dll, and DXGI.dll'
Write-Host "SHA-256: $sha256"
Write-Warning 'Milestone 6 adds a native D3D11/DXGI solid-clear demo and runtime frame timing. Native rendering must be validated on an interactive Windows desktop. Shader/geometry rendering, device-loss recovery, resize handling, and persistent window/event loops remain unsupported.' 
