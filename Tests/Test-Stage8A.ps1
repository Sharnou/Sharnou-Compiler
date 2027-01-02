[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compilerPath = Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$peVerifierPath = Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$frontendSource = Join-Path $repoRoot 'Compiler\Stage8AFrontend.sharnou'
$exampleRoot = Join-Path $repoRoot 'Examples\Stage8A'
$evidenceRoot = Join-Path $repoRoot 'Build\Stage8AEvidence'
$encoding = [Text.UTF8Encoding]::new($false)
$nl = [string][char]10
$script:Passed = 0
$script:Failed = 0
$script:ExecutableEvidence = [Collections.Generic.List[object]]::new()

function Record-Stage8A {
    param([string] $Name, [bool] $Pass, [string] $Detail = '')
    if ($Pass) {
        $script:Passed = $script:Passed + 1
        Write-Host ("PASS: " + $Name) -ForegroundColor Green
    } else {
        $script:Failed = $script:Failed + 1
        Write-Host ("FAIL: " + $Name + " - " + $Detail) -ForegroundColor Red
    }
}
function Get-Stage8Output {
    param([string] $Executable)
    $raw = @(& $Executable 2>&1)
    $exitCode = [int]$LASTEXITCODE
    $lines = @($raw | ForEach-Object { [string]$_ })
    return [pscustomobject]@{ ExitCode=$exitCode; Lines=$lines; Text=($lines -join $nl) }
}
function Read-Stage8Integer {
    param([string[]] $Lines, [ref] $Cursor)
    if ($Cursor.Value -ge $Lines.Count) { throw 'Stage 1 frontend output ended while reading an integer record.' }
    $value = 0L
    if (-not [long]::TryParse([string]$Lines[$Cursor.Value], [Globalization.NumberStyles]::Integer, [Globalization.CultureInfo]::InvariantCulture, [ref]$value)) {
        throw ("Stage 1 frontend emitted a non-integer record at line {0}: [{1}]." -f ($Cursor.Value + 1),$Lines[$Cursor.Value])
    }
    $Cursor.Value = [int]$Cursor.Value + 1
    return $value
}
function Convert-Stage8AcceptedDump {
    param([string[]] $Lines)
    if ($Lines.Count -lt 5 -or $Lines[0] -cne 'ACCEPT' -or $Lines[1] -cne 'TOKENS') {
        throw ("Expected ACCEPT/TOKENS header, received: " + (($Lines | Select-Object -First 8) -join ' | '))
    }
    $cursor = 2
    $tokenCount = [int](Read-Stage8Integer -Lines $Lines -Cursor ([ref]$cursor))
    if ($tokenCount -lt 1 -or ($cursor + ($tokenCount * 5)) -ge $Lines.Count) { throw 'Stage 1 token dump has an invalid count or truncated records.' }
    $tokens = [Collections.Generic.List[object]]::new()
    for ($i=0; $i -lt $tokenCount; $i++) {
        $tokens.Add([pscustomobject]@{
            Kind=[int](Read-Stage8Integer -Lines $Lines -Cursor ([ref]$cursor))
            Start=[int](Read-Stage8Integer -Lines $Lines -Cursor ([ref]$cursor))
            Length=[int](Read-Stage8Integer -Lines $Lines -Cursor ([ref]$cursor))
            Line=[int](Read-Stage8Integer -Lines $Lines -Cursor ([ref]$cursor))
            Column=[int](Read-Stage8Integer -Lines $Lines -Cursor ([ref]$cursor))
        })
    }
    if ($Lines[$cursor] -cne 'AST') { throw 'Stage 1 frontend omitted the AST section marker.' }
    $cursor = $cursor + 1
    $root = [int](Read-Stage8Integer -Lines $Lines -Cursor ([ref]$cursor))
    $nodeCount = [int](Read-Stage8Integer -Lines $Lines -Cursor ([ref]$cursor))
    if ($nodeCount -lt 1 -or ($cursor + ($nodeCount * 10)) -ne $Lines.Count) { throw 'Stage 1 AST node count does not exactly cover the remaining canonical dump.' }
    $nodes = [Collections.Generic.List[object]]::new()
    for ($i=0; $i -lt $nodeCount; $i++) {
        $nodes.Add([pscustomobject]@{
            Kind=[int](Read-Stage8Integer -Lines $Lines -Cursor ([ref]$cursor))
            Operator=[int](Read-Stage8Integer -Lines $Lines -Cursor ([ref]$cursor))
            Left=[int](Read-Stage8Integer -Lines $Lines -Cursor ([ref]$cursor))
            Right=[int](Read-Stage8Integer -Lines $Lines -Cursor ([ref]$cursor))
            NextSibling=[int](Read-Stage8Integer -Lines $Lines -Cursor ([ref]$cursor))
            Start=[int](Read-Stage8Integer -Lines $Lines -Cursor ([ref]$cursor))
            End=[int](Read-Stage8Integer -Lines $Lines -Cursor ([ref]$cursor))
            Line=[int](Read-Stage8Integer -Lines $Lines -Cursor ([ref]$cursor))
            Column=[int](Read-Stage8Integer -Lines $Lines -Cursor ([ref]$cursor))
            Auxiliary=[int](Read-Stage8Integer -Lines $Lines -Cursor ([ref]$cursor))
        })
    }
    return [pscustomobject]@{ Tokens=$tokens.ToArray(); Nodes=$nodes.ToArray(); Root=$root; TokenCount=$tokenCount; NodeCount=$nodeCount }
}
function Get-Stage0TokenKind {
    param([object] $Token)
    if ([string]$Token.Kind -ceq 'Integer') { return 2 }
    if ([string]$Token.Kind -ceq 'String') { return 3 }
    if ([string]$Token.Kind -ceq 'EOF') { return 0 }
    $keywordKinds = @{
        'true'=4; 'false'=5; 'struct'=6; 'fn'=7; 'let'=8; 'if'=9; 'else'=10; 'while'=11;
        'break'=12; 'continue'=13; 'return'=14; 'print'=15; 'Ptr'=16; 'Slice'=17;
        'import'=18; 'new'=19; 'null'=20; 'as'=21; 'trunc'=22
    }
    if ([string]$Token.Kind -ceq 'Identifier') {
        if ($keywordKinds.ContainsKey([string]$Token.Text)) { return [int]$keywordKinds[[string]$Token.Text] }
        return 1
    }
    $symbolKinds = @{
        '{'=100; '}'=101; '('=102; ')'=103; '['=104; ']'=105; ';'=106; ','=107; ':'=108;
        '='=109; '+'=110; '-'=111; '*'=112; '/'=113; '!'=114; '<'=115; '>'=116;
        '&&'=117; '||'=118; '=='=119; '!='=120; '<='=121; '>='=122; '->'=123;
        '..'=124; '.'=125; '&'=126; '@'=128
    }
    if ([string]$Token.Kind -ceq 'Symbol' -and $symbolKinds.ContainsKey([string]$Token.Text)) { return [int]$symbolKinds[[string]$Token.Text] }
    throw ("Unsupported Stage0 reference token Kind={0} Text=[{1}]." -f $Token.Kind,$Token.Text)
}
function Get-Count {
    param([object] $Object, [string] $Name)
    if ($null -eq $Object) { return 0 }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property) { return 0 }
    return [int]$property.Value
}
function Get-MapCount {
    param([hashtable] $Map, [string] $Name)
    if ($null -ne $Map -and $Map.ContainsKey($Name)) { return [int]$Map[$Name] }
    return 0
}
function Get-Stage8NodeText {
    param([int] $NodeId, [object[]] $Nodes, [string] $SourceText)
    if ($NodeId -lt 0) { return '' }
    if ($NodeId -ge $Nodes.Count) { throw 'AST declaration points outside the canonical node table.' }
    $node = $Nodes[$NodeId]
    return $SourceText.Substring([int]$node.Start,[int]($node.End - $node.Start))
}
function Convert-Stage8TypeForComparison {
    param([string] $TypeText)
    $value = ([string]$TypeText).Replace(' ','').Replace('`t','')
    $value = $value.Replace('Int64[]','Array<Int64>').Replace('Byte[]','Array<UInt8>').Replace('UInt8[]','Array<UInt8>').Replace('Slice<Byte>','Slice<UInt8>')
    return $value
}
function Assert-Stage8AstShape {
    param([object] $Dump, [object] $Reference, [byte[]] $SourceBytes)
    $nodes = @($Dump.Nodes)
    if ($Dump.Root -lt 0 -or $Dump.Root -ge $nodes.Count -or $nodes[$Dump.Root].Kind -ne 1) { throw 'AST root is not a valid Program node.' }
    foreach ($node in $nodes) {
        if ($node.Start -lt 0 -or $node.End -lt $node.Start -or $node.End -gt $SourceBytes.Length -or $node.Line -lt 1 -or $node.Column -lt 1) {
            throw ("AST node {0} has an invalid source span." -f [array]::IndexOf($nodes,$node))
        }
        foreach ($child in @($node.Left,$node.Right,$node.NextSibling)) {
            if ($child -lt -1 -or $child -ge $nodes.Count) { throw 'AST child/sibling reference escapes the canonical node array.' }
        }
    }

    $actualKinds = @{}
    foreach ($node in $nodes) {
        $key = [string]$node.Kind
        if (-not $actualKinds.ContainsKey($key)) { $actualKinds[$key] = 0 }
        $actualKinds[$key] = [int]$actualKinds[$key] + 1
    }
    $expectedExpr = $Reference.AstShape.ExpressionCounts
    $expected = @{
        'Integer'= (Get-Count $expectedExpr 'Integer');
        'String'= (Get-Count $expectedExpr 'String');
        'Boolean'= (Get-Count $expectedExpr 'Boolean');
        'Null'= (Get-Count $expectedExpr 'Null');
        'Arithmetic'= ((Get-Count $expectedExpr 'Binary') + (Get-Count $expectedExpr 'Concat'));
        'Comparison'= (Get-Count $expectedExpr 'Comparison');
        'Logical'= (Get-Count $expectedExpr 'Logical');
        'UnaryLike'= ((Get-Count $expectedExpr 'Unary') + (Get-Count $expectedExpr 'Not') + (Get-Count $expectedExpr 'AddressOf') + (Get-Count $expectedExpr 'Dereference'));
        'CallLike'= ((Get-Count $expectedExpr 'Call') + (Get-Count $expectedExpr 'Length') + (Get-Count $expectedExpr 'Substring'));
        'Index'= (Get-Count $expectedExpr 'Index');
        'SliceRange'= (Get-Count $expectedExpr 'SliceRange');
        'StructField'= (Get-Count $expectedExpr 'StructField');
        'NewArray'= (Get-Count $expectedExpr 'NewArray');
        'Cast'= (Get-Count $expectedExpr 'Cast')
    }
    $actual = @{
        'Integer'= (Get-MapCount $actualKinds '21');
        'String'= (Get-MapCount $actualKinds '22');
        'Boolean'= (Get-MapCount $actualKinds '23');
        'Null'= (Get-MapCount $actualKinds '24');
        'Arithmetic'= ((Get-MapCount $actualKinds '27') + (Get-MapCount $actualKinds '28'));
        'Comparison'= (Get-MapCount $actualKinds '29');
        'Logical'= ((Get-MapCount $actualKinds '30') + (Get-MapCount $actualKinds '31'));
        'UnaryLike'= (Get-MapCount $actualKinds '26');
        'CallLike'= (Get-MapCount $actualKinds '25');
        'Index'= (Get-MapCount $actualKinds '32');
        'SliceRange'= (Get-MapCount $actualKinds '33');
        'StructField'= (Get-MapCount $actualKinds '34');
        'NewArray'= (Get-MapCount $actualKinds '35');
        'Cast'= (Get-MapCount $actualKinds '36')
    }
    foreach ($key in $expected.Keys) {
        if ([int]$expected[$key] -ne [int]$actual[$key]) {
            throw ("Stage0/Stage1 AST node-shape mismatch for {0}: Stage0={1}, Stage1={2}." -f $key,$expected[$key],$actual[$key])
        }
    }

    $statementMap = @{
        Let='9'; Assign='10'; LValueAssign='10'; IndexAssign='10'; StructFieldAssign='10';
        If='11'; While='12'; Break='13'; Continue='14'; Return='15'; Print='16'
    }
    $expectedStatements = @{}
    foreach ($property in $Reference.AstShape.StatementCounts.PSObject.Properties) {
        if ($statementMap.ContainsKey([string]$property.Name)) {
            $mapped = [string]$statementMap[[string]$property.Name]
            if (-not $expectedStatements.ContainsKey($mapped)) { $expectedStatements[$mapped] = 0 }
            $expectedStatements[$mapped] = [int]$expectedStatements[$mapped] + [int]$property.Value
        }
    }
    foreach ($mapped in $expectedStatements.Keys) {
        $observed = Get-MapCount $actualKinds $mapped
        if ([int]$observed -ne [int]$expectedStatements[$mapped]) {
            throw ("Stage0/Stage1 statement-shape mismatch for node kind {0}: Stage0={1}, Stage1={2}." -f $mapped,$expectedStatements[$mapped],$observed)
        }
    }

    $expectedOperatorMap = @{
        'Binary:+'='28:110'; 'Binary:-'='28:111'; 'Binary:*'='27:112'; 'Binary:/'='27:113';
        'Comparison:<'='29:115'; 'Comparison:>'='29:116'; 'Comparison:=='='29:119';
        'Comparison:!='='29:120'; 'Comparison:<='='29:121'; 'Comparison:>='='29:122';
        'Logical:&&'='30:117'; 'Logical:||'='31:118';
        'Not:!'='26:114'; 'Unary:+'='26:110'; 'Unary:-'='26:111'
    }
    $observedOperators = @{}
    foreach ($node in $nodes) {
        $key = [string]$node.Kind + ':' + [string]$node.Operator
        if (-not $observedOperators.ContainsKey($key)) { $observedOperators[$key] = 0 }
        $observedOperators[$key] = [int]$observedOperators[$key] + 1
    }
    foreach ($property in $Reference.AstShape.OperatorCounts.PSObject.Properties) {
        $refKey = [string]$property.Name
        if ($expectedOperatorMap.ContainsKey($refKey)) {
            $targetKey = [string]$expectedOperatorMap[$refKey]
            if (-not $observedOperators.ContainsKey($targetKey)) { $observedOperators[$targetKey] = 0 }
            if ([int]$observedOperators[$targetKey] -ne [int]$property.Value) {
                throw ("Stage0/Stage1 operator-shape mismatch for {0}: Stage0={1}, Stage1={2}." -f $refKey,$property.Value,$observedOperators[$targetKey])
            }
        }
    }
    if ((Get-MapCount $actualKinds '2') -ne @($Reference.AstShape.Structs).Count) { throw 'Stage0/Stage1 struct declaration counts differ.' }
    if ((Get-MapCount $actualKinds '4') -ne @($Reference.AstShape.Functions).Count) { throw 'Stage0/Stage1 function declaration counts differ.' }

    $sourceText = [Text.Encoding]::ASCII.GetString($SourceBytes)
    $stage1Functions = [Collections.Generic.List[object]]::new()
    foreach ($functionNode in @($nodes | Where-Object { $_.Kind -eq 4 })) {
        $signature = $nodes[[int]$functionNode.Left]
        if ($signature.Kind -ne 38) { throw 'Function node does not retain its canonical FunctionSignature child.' }
        $parameters = [Collections.Generic.List[object]]::new()
        $parameterId = [int]$signature.Right
        $seenParameters = [Collections.Generic.HashSet[int]]::new()
        while ($parameterId -ge 0) {
            if ($parameterId -ge $nodes.Count -or -not $seenParameters.Add($parameterId)) { throw 'Function parameter sibling chain is invalid or cyclic.' }
            $parameter = $nodes[$parameterId]
            if ($parameter.Kind -ne 7) { throw 'Function signature sibling chain contains a non-Parameter node.' }
            $parameters.Add([pscustomobject]@{
                Name=(Get-Stage8NodeText -NodeId ([int]$parameter.Left) -Nodes $nodes -SourceText $sourceText)
                Type=(Convert-Stage8TypeForComparison (Get-Stage8NodeText -NodeId ([int]$parameter.Right) -Nodes $nodes -SourceText $sourceText))
            })
            $parameterId = [int]$parameter.NextSibling
        }
        $stage1Functions.Add([pscustomobject]@{
            Name=(Get-Stage8NodeText -NodeId ([int]$signature.Left) -Nodes $nodes -SourceText $sourceText)
            ReturnType=(Convert-Stage8TypeForComparison (Get-Stage8NodeText -NodeId ([int]$signature.Auxiliary) -Nodes $nodes -SourceText $sourceText))
            Parameters=$parameters.ToArray()
        })
    }
    $stage0Functions = @($Reference.AstShape.Functions)
    if ($stage1Functions.Count -ne $stage0Functions.Count) { throw 'Stage0/Stage1 function signature counts differ.' }
    for ($functionIndex=0; $functionIndex -lt $stage0Functions.Count; $functionIndex++) {
        $expectedFunction = $stage0Functions[$functionIndex]
        $actualFunction = $stage1Functions[$functionIndex]
        if ([string]$expectedFunction.Name -cne [string]$actualFunction.Name -or [string]$expectedFunction.ReturnType -cne [string]$actualFunction.ReturnType) {
            throw ("Stage0/Stage1 function name/return type differs at declaration {0}." -f $functionIndex)
        }
        if ((ConvertTo-Json -InputObject @($expectedFunction.Parameters) -Depth 8 -Compress) -cne (ConvertTo-Json -InputObject @($actualFunction.Parameters) -Depth 8 -Compress)) {
            throw ("Stage0/Stage1 typed parameter list differs for function {0}." -f $expectedFunction.Name)
        }
    }

    $stage1Structs = [Collections.Generic.List[object]]::new()
    foreach ($structNode in @($nodes | Where-Object { $_.Kind -eq 2 })) {
        $fields = [Collections.Generic.List[object]]::new()
        $fieldId = [int]$structNode.Right
        $seenFields = [Collections.Generic.HashSet[int]]::new()
        while ($fieldId -ge 0) {
            if ($fieldId -ge $nodes.Count -or -not $seenFields.Add($fieldId)) { throw 'Struct field sibling chain is invalid or cyclic.' }
            $field = $nodes[$fieldId]
            if ($field.Kind -ne 3) { throw 'Struct field sibling chain contains a non-StructField node.' }
            $fields.Add([pscustomobject]@{
                Name=(Get-Stage8NodeText -NodeId ([int]$field.Left) -Nodes $nodes -SourceText $sourceText)
                Type=(Convert-Stage8TypeForComparison (Get-Stage8NodeText -NodeId ([int]$field.Right) -Nodes $nodes -SourceText $sourceText))
            })
            $fieldId = [int]$field.NextSibling
        }
        $stage1Structs.Add([pscustomobject]@{
            Name=(Get-Stage8NodeText -NodeId ([int]$structNode.Left) -Nodes $nodes -SourceText $sourceText)
            Fields=$fields.ToArray()
        })
    }
    $stage0Structs = @($Reference.AstShape.Structs)
    for ($structIndex=0; $structIndex -lt $stage0Structs.Count; $structIndex++) {
        if ([string]$stage0Structs[$structIndex].Name -cne [string]$stage1Structs[$structIndex].Name) { throw 'Stage0/Stage1 struct names differ.' }
        $expectedFields = @($stage0Structs[$structIndex].Fields | ForEach-Object { [pscustomobject]@{Name=[string]$_.Name;Type=[string]$_.Type} })
        if ((ConvertTo-Json -InputObject $expectedFields -Depth 8 -Compress) -cne (ConvertTo-Json -InputObject @($stage1Structs[$structIndex].Fields) -Depth 8 -Compress)) {
            throw ("Stage0/Stage1 fields or field types differ in struct {0}." -f $stage0Structs[$structIndex].Name)
        }
    }

    # Validate an actual precedence subtree: additive root with multiplicative right child.
    $sawPrecedence = $false
    foreach ($node in $nodes) {
        if ($node.Kind -eq 28 -and $node.Operator -eq 110 -and $node.Left -ge 0 -and $node.Right -ge 0) {
            if ($nodes[$node.Right].Kind -eq 27 -and $nodes[$node.Right].Operator -eq 112) { $sawPrecedence = $true }
        }
    }
    if (-not $sawPrecedence -and (Get-Count $Reference.AstShape.OperatorCounts 'Binary:*') -gt 0 -and (Get-Count $Reference.AstShape.OperatorCounts 'Binary:+') -gt 0) {
        throw 'Canonical AST did not preserve multiplicative precedence beneath the additive operator.'
    }

    $sawLogicalPrecedence = $false
    foreach ($node in $nodes) {
        if ($node.Kind -eq 31 -and $node.Operator -eq 118 -and $node.Right -ge 0) {
            $right = $nodes[[int]$node.Right]
            if ($right.Kind -eq 30 -and $right.Operator -eq 117) { $sawLogicalPrecedence = $true }
        }
    }
    if (-not $sawLogicalPrecedence -and (Get-Count $Reference.AstShape.OperatorCounts 'Logical:&&') -gt 0 -and (Get-Count $Reference.AstShape.OperatorCounts 'Logical:||') -gt 0) {
        throw 'Canonical AST did not preserve logical AND precedence above logical OR.'
    }
}
function Invoke-Stage8AReference {
    param([string] $Source, [string] $OutputExe, [string] $DumpPath, [string] $IrPath)
    & $compilerPath -Source $Source -Output $OutputExe -EmitFrontendDumpPath $DumpPath -EmitIRPath $IrPath
    if (-not (Test-Path -LiteralPath $OutputExe -PathType Leaf)) { throw 'Stage0 reference compiler did not produce a native PE executable.' }
    if (-not (Test-Path -LiteralPath $DumpPath -PathType Leaf)) { throw 'Stage0 reference compiler did not produce the token/AST-shape reference dump.' }
    if (-not (Test-Path -LiteralPath $IrPath -PathType Leaf)) { throw 'Stage0 reference compiler did not produce the reference SharnouIR dump.' }
    & $peVerifierPath -Path $OutputExe
}
function Invoke-Stage8AFrontend {
    param([string] $InputPath)
    Copy-Item -LiteralPath $InputPath -Destination (Join-Path $evidenceRoot 'Input.sharnou') -Force
    # read_file uses a relative native file path. Keep the frontend process CWD
    # identical to the directory holding Input.sharnou; PowerShell provider
    # location alone is not a reliable native-process working-directory contract.
    $previousDirectory = [Environment]::CurrentDirectory
    Push-Location $evidenceRoot
    try {
        [Environment]::CurrentDirectory = $evidenceRoot
        $result = Get-Stage8Output -Executable (Join-Path $evidenceRoot 'Stage1Frontend.exe')
    } finally {
        [Environment]::CurrentDirectory = $previousDirectory
        Pop-Location
    }
    if ($result.ExitCode -ne 0) { throw ("Stage1 frontend exited {0}: {1}" -f $result.ExitCode,$result.Text) }
    return $result
}

if (Test-Path -LiteralPath $evidenceRoot) { Remove-Item -LiteralPath $evidenceRoot -Recurse -Force }
$null = New-Item -ItemType Directory -Path $evidenceRoot -Force
$frontendExe = Join-Path $evidenceRoot 'Stage1Frontend.exe'
$frontendIr = Join-Path $evidenceRoot 'Stage1Frontend.ir.json'

try {
    & $compilerPath -Source $frontendSource -Output $frontendExe -EmitIRPath $frontendIr
    if (-not (Test-Path -LiteralPath $frontendExe -PathType Leaf)) { throw 'Sharnou Stage0 did not emit Stage1Frontend.exe.' }
    if (-not (Test-Path -LiteralPath $frontendIr -PathType Leaf)) { throw 'Sharnou Stage0 did not emit the Stage1 frontend IR.' }
    & $peVerifierPath -Path $frontendExe
    $script:ExecutableEvidence.Add([pscustomobject]@{ Name='Stage1Frontend.exe'; Path=$frontendExe; SHA256=(Get-FileHash -LiteralPath $frontendExe -Algorithm SHA256).Hash })
    Record-Stage8A -Name 'Compile the Sharnou-authored lexer/parser/AST into Stage1Frontend.exe and verify AMD64 PE32+' -Pass $true
} catch {
    Record-Stage8A -Name 'Compile and verify Stage1Frontend.exe' -Pass $false -Detail $_.Exception.Message
    throw
}

$positiveCases = @(
    '01-FunctionsStructsAndControlFlow.sharnou',
    '02-ArraysSlicesAndIndexing.sharnou',
    '03-StringsCastsAndPointers.sharnou'
)
$positiveIndex = 0
foreach ($fixtureName in $positiveCases) {
    $positiveIndex = $positiveIndex + 1
    $sourcePath = Join-Path $exampleRoot $fixtureName
    $referenceExe = Join-Path $evidenceRoot ("Stage0-reference-{0:D2}.exe" -f $positiveIndex)
    $referenceDumpPath = Join-Path $evidenceRoot ("Stage0-reference-{0:D2}.frontend.json" -f $positiveIndex)
    $referenceIrPath = Join-Path $evidenceRoot ("Stage0-reference-{0:D2}.ir.json" -f $positiveIndex)
    try {
        Invoke-Stage8AReference -Source $sourcePath -OutputExe $referenceExe -DumpPath $referenceDumpPath -IrPath $referenceIrPath
        $reference = Get-Content -LiteralPath $referenceDumpPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ([string]$reference.Schema -cne 'Sharnou.Stage0.FrontendTokensAndShape.v1') { throw 'Unexpected Stage0 frontend reference schema.' }
        Record-Stage8A -Name ("Stage0 independent parse/compile and PE verification: " + $fixtureName) -Pass $true
    } catch {
        Record-Stage8A -Name ("Stage0 reference compile: " + $fixtureName) -Pass $false -Detail $_.Exception.Message
        throw
    }

    try {
        $stage1 = Invoke-Stage8AFrontend -InputPath $sourcePath
        $dump = Convert-Stage8AcceptedDump -Lines $stage1.Lines
        Record-Stage8A -Name ("Stage1 native frontend accepts " + $fixtureName) -Pass $true
    } catch {
        Record-Stage8A -Name ("Stage1 native frontend parse: " + $fixtureName) -Pass $false -Detail $_.Exception.Message
        throw
    }

    try {
        $referenceTokens = @($reference.Modules[0].Tokens)
        if ($referenceTokens.Count -ne $dump.Tokens.Count) { throw ("Token count differs: Stage0={0}, Stage1={1}." -f $referenceTokens.Count,$dump.Tokens.Count) }
        for ($tokenIndex=0; $tokenIndex -lt $referenceTokens.Count; $tokenIndex++) {
            $expectedToken = $referenceTokens[$tokenIndex]
            $actualToken = $dump.Tokens[$tokenIndex]
            $expectedKind = Get-Stage0TokenKind -Token $expectedToken
            foreach ($field in @('Start','Length','Line','Column')) {
                if ([int]$expectedToken.$field -ne [int]$actualToken.$field) {
                    throw ("Token {0} {1} differs: Stage0={2}, Stage1={3}." -f $tokenIndex,$field,$expectedToken.$field,$actualToken.$field)
                }
            }
            if ($expectedKind -ne $actualToken.Kind) { throw ("Token {0} Kind differs: Stage0={1}, Stage1={2}." -f $tokenIndex,$expectedKind,$actualToken.Kind) }
        }
        Record-Stage8A -Name ("Differential Stage0/Stage1 token kind and exact source-span equivalence: " + $fixtureName) -Pass $true
    } catch {
        Record-Stage8A -Name ("Differential token equivalence: " + $fixtureName) -Pass $false -Detail $_.Exception.Message
        throw
    }

    try {
        $sourceBytes = [IO.File]::ReadAllBytes($sourcePath)
        Assert-Stage8AstShape -Dump $dump -Reference $reference -SourceBytes $sourceBytes
        Record-Stage8A -Name ("Differential Stage0/Stage1 canonical AST shape, declarations, operators and precedence: " + $fixtureName) -Pass $true
        foreach ($token in $dump.Tokens) {
            if ($token.Start -lt 0 -or $token.Length -lt 0 -or ($token.Start + $token.Length) -gt $sourceBytes.Length -or $token.Line -lt 1 -or $token.Column -lt 1) {
                throw 'A Stage1 token has an invalid source span.'
            }
        }
        Record-Stage8A -Name ("Validate token and AST source-span boundaries: " + $fixtureName) -Pass $true
    } catch {
        Record-Stage8A -Name ("Differential AST/span verification: " + $fixtureName) -Pass $false -Detail $_.Exception.Message
        throw
    }

    try {
        $repeat = Invoke-Stage8AFrontend -InputPath $sourcePath
        if ($repeat.Text -cne $stage1.Text) { throw 'Repeated parsing produced a different token/AST dump.' }
        Record-Stage8A -Name ("Deterministic canonical token/AST dump: " + $fixtureName) -Pass $true
    } catch {
        Record-Stage8A -Name ("Deterministic dump: " + $fixtureName) -Pass $false -Detail $_.Exception.Message
        throw
    }

    $script:ExecutableEvidence.Add([pscustomobject]@{ Name=$fixtureName; Path=$referenceExe; SHA256=(Get-FileHash -LiteralPath $referenceExe -Algorithm SHA256).Hash })
}

$negativeCases = @(
    [pscustomobject]@{ Name='invalid annotation marker in expression'; Source='let x = @;'; Stage1='REJECT_PARSE'; Line=1; Column=9 },
    [pscustomobject]@{ Name='unterminated string'; Source='let text: String = "open'; Stage1='REJECT_LEXER'; Line=1; Column=20 },
    [pscustomobject]@{ Name='unterminated block comment'; Source='/* never closed'; Stage1='REJECT_LEXER'; Line=1; Column=1 },
    [pscustomobject]@{ Name='missing print closing parenthesis'; Source='print(1;'; Stage1='REJECT_PARSE'; Line=1; Column=8 },
    [pscustomobject]@{ Name='malformed typed parameter'; Source='fn broken(value Int32): Int32 { return value; }'; Stage1='REJECT_PARSE'; Line=1; Column=17 },
    [pscustomobject]@{ Name='missing statement terminator'; Source='let value = 1'; Stage1='REJECT_PARSE'; Line=1; Column=14 }
)
$negativeIndex = 0
foreach ($case in $negativeCases) {
    $negativeIndex = $negativeIndex + 1
    $sourcePath = Join-Path $evidenceRoot ("negative-{0:D2}.sharnou" -f $negativeIndex)
    $referenceExe = Join-Path $evidenceRoot ("negative-{0:D2}-stage0.exe" -f $negativeIndex)
    [IO.File]::WriteAllText($sourcePath,[string]$case.Source,$encoding)
    $stage0Rejected = $false
    $stage0Diagnostic = ''
    try {
        & $compilerPath -Source $sourcePath -Output $referenceExe
    } catch {
        $stage0Rejected = $true
        $stage0Diagnostic = [string]$_.Exception.Message
    }
    if (-not $stage0Rejected -or (Test-Path -LiteralPath $referenceExe)) {
        Record-Stage8A -Name ("Stage0 fail-closed rejection: " + $case.Name) -Pass $false -Detail 'Stage0 accepted the malformed program or left an executable.'
        throw ("Stage0 did not fail closed for {0}." -f $case.Name)
    }
    Record-Stage8A -Name ("Stage0 fail-closed rejection: " + $case.Name) -Pass $true

    try {
        $stage1 = Invoke-Stage8AFrontend -InputPath $sourcePath
        if ($stage1.Lines.Count -lt 1 -or $stage1.Lines[0] -cne [string]$case.Stage1) {
            throw ("Expected {0}, received [{1}]." -f $case.Stage1,$stage1.Text)
        }
        $line = 0L
        $column = 0L
        if ([string]$case.Stage1 -ceq 'REJECT_LEXER') {
            if ($stage1.Lines.Count -lt 5) { throw 'Lexical rejection omitted the offending span.' }
            $line = [long]$stage1.Lines[3]
            $column = [long]$stage1.Lines[4]
        } else {
            if ($stage1.Lines.Count -lt 11) { throw 'Parser rejection omitted its canonical error node.' }
            $line = [long]$stage1.Lines[9]
            $column = [long]$stage1.Lines[10]
        }
        if ($line -ne [int]$case.Line -or $column -ne [int]$case.Column) {
            throw ("Expected Stage1 diagnostic at line {0}, column {1}; received line {2}, column {3}." -f $case.Line,$case.Column,$line,$column)
        }
        Record-Stage8A -Name ("Stage1 source-located rejection: " + $case.Name) -Pass $true
    } catch {
        Record-Stage8A -Name ("Stage1 source-located rejection: " + $case.Name) -Pass $false -Detail $_.Exception.Message
        throw
    }
    if ($stage0Diagnostic -notmatch '\(line\s+\d+,\s*column\s+\d+\)') {
        Record-Stage8A -Name ("Stage0 source-located diagnostic: " + $case.Name) -Pass $false -Detail $stage0Diagnostic
        throw ("Stage0 diagnostic lacks line/column data for {0}." -f $case.Name)
    }
    Record-Stage8A -Name ("Stage0 source-located diagnostic: " + $case.Name) -Pass $true
}

$manifest = [pscustomobject]@{
    Schema = 'Sharnou.Stage8A.Evidence.v1'
    Result = $(if ($script:Failed -eq 0) { 'PASS' } else { 'FAIL' })
    Passed = $script:Passed
    Failed = $script:Failed
    Total = ($script:Passed + $script:Failed)
    Target = [pscustomobject]@{ OS='Windows Server 2022'; Architecture='AMD64'; ObjectFormat='PE32+' }
    Frontend = [pscustomobject]@{ Source='Compiler/Stage8AFrontend.sharnou'; Executable='Stage1Frontend.exe'; SHA256=(Get-FileHash -LiteralPath $frontendExe -Algorithm SHA256).Hash }
    Executables = @($script:ExecutableEvidence)
    PositiveFixtures = $positiveCases
    NegativeFixtureCount = $negativeCases.Count
}
$manifestPath = Join-Path $evidenceRoot 'stage8a-frontend-evidence.json'
[IO.File]::WriteAllText($manifestPath,(ConvertTo-Json -InputObject $manifest -Depth 20),$encoding)
Write-Host ("Stage 8A self-hosting frontend tests: {0} passed, {1} failed, {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
if ($script:Failed -ne 0) { throw 'Stage 8A self-hosting frontend qualification failed.' }
Write-Host 'Stage 8A self-hosting lexer, parser, AST, token-differential, AST-shape and PE verification result: PASS' -ForegroundColor Green
