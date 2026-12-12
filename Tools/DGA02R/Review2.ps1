[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$script:Claims = New-Object System.Collections.ArrayList
$script:Findings = New-Object System.Collections.ArrayList

function Add-Claim {
    param([string]$Id,[string]$Disposition,[string]$Evidence,[string]$Limit = '')
    [void]$script:Claims.Add([pscustomobject][ordered]@{
        id = $Id
        disposition = $Disposition
        evidence = $Evidence
        limitation = $Limit
    })
}
function Add-Finding {
    param([string]$Id,[string]$Severity,[string]$Message)
    [void]$script:Findings.Add([pscustomobject][ordered]@{
        id = $Id
        severity = $Severity
        message = $Message
    })
}
function Get-Prop {
    param([AllowNull()][object]$Object,[string]$Name,[object]$Default = $null)
    if ($null -eq $Object) { return $Default }
    if ($Object -is [System.Collections.IDictionary]) {
        foreach ($key in $Object.Keys) {
            if ([string]$key -ceq $Name) { return $Object[$key] }
        }
    }
    return $Default
}
function Get-Names {
    param([AllowNull()][object]$Object)
    if ($null -eq $Object -or $Object -isnot [System.Collections.IDictionary]) { return @() }
    return @($Object.Keys | ForEach-Object { [string]$_ })
}
function Has-Prop {
    param([AllowNull()][object]$Object,[string]$Name)
    if ($null -eq $Object -or $Object -isnot [System.Collections.IDictionary]) { return $false }
    foreach ($key in $Object.Keys) {
        if ([string]$key -ceq $Name) { return $true }
    }
    return $false
}
function Convert-JsonElement {
    param([System.Text.Json.JsonElement]$Element,[string]$Path = '$')
    switch ($Element.ValueKind.ToString()) {
        'Object' {
            $map = [System.Collections.Specialized.OrderedDictionary]::new([System.StringComparer]::Ordinal)
            $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
            foreach ($property in $Element.EnumerateObject()) {
                $name = [string]$property.Name
                if (-not $seen.Add($name)) { throw ("Duplicate decoded property " + $name + " at " + $Path) }
                $child = Convert-JsonElement -Element $property.Value -Path ($Path + '/' + $name)
                $map.Add($name,$child)
            }
            return ,$map
        }
        'Array' {
            $items = New-Object System.Collections.ArrayList
            foreach ($item in $Element.EnumerateArray()) {
                $child = Convert-JsonElement -Element $item -Path $Path
                [void]$items.Add($child)
            }
            return ,($items.ToArray())
        }
        'String' { return ,$Element.GetString() }
        'Number' {
            [long]$integer = 0
            if ($Element.TryGetInt64([ref]$integer)) { return ,$integer }
            [decimal]$decimal = 0
            if ($Element.TryGetDecimal([ref]$decimal)) { return ,$decimal }
            [double]$number = 0
            if ($Element.TryGetDouble([ref]$number)) { return ,$number }
            throw ("Number outside supported range at " + $Path)
        }
        'True' { return ,$true }
        'False' { return ,$false }
        'Null' { return ,$null }
        default { throw ("Unsupported JSON token at " + $Path) }
    }
}
function Read-StrictJsonBytes {
    param([byte[]]$Bytes,[int]$MaximumBytes = 4194304)
    if ($Bytes.Length -gt $MaximumBytes) { throw 'JSON byte limit exceeded.' }
    if ($Bytes.Length -ge 3 -and $Bytes[0] -eq 239 -and $Bytes[1] -eq 187 -and $Bytes[2] -eq 191) {
        throw 'UTF-8 BOM is forbidden.'
    }
    $decoder = [System.Text.UTF8Encoding]::new($false,$true)
    $text = $decoder.GetString($Bytes)
    $options = [System.Text.Json.JsonDocumentOptions]::new()
    $options.AllowTrailingCommas = $false
    $options.CommentHandling = [System.Text.Json.JsonCommentHandling]::Disallow
    $options.MaxDepth = 256
    $document = $null
    try {
        $document = [System.Text.Json.JsonDocument]::Parse($text,$options)
        return ,(Convert-JsonElement -Element $document.RootElement -Path '$')
    } finally {
        if ($null -ne $document) { $document.Dispose() }
    }
}
function Read-StrictJsonFile {
    param([string]$Path,[int]$MaximumBytes = 4194304)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw ("Missing JSON input " + $Path) }
    $file = Get-Item -LiteralPath $Path
    if ($file.Length -gt $MaximumBytes) { throw 'JSON file byte limit exceeded.' }
    $bytes = [System.IO.File]::ReadAllBytes($file.FullName)
    return ,(Read-StrictJsonBytes -Bytes $bytes -MaximumBytes $MaximumBytes)
}
function Convert-CanonicalJson {
    param([AllowNull()][object]$Value)
    if ($null -eq $Value) { return 'null' }
    if ($Value -is [string]) { return (ConvertTo-Json -InputObject ([string]$Value) -Compress) }
    if ($Value -is [bool]) {
        if ($Value) { return 'true' }
        return 'false'
    }
    if ($Value -is [System.Collections.IDictionary]) {
        $keys = [string[]]@($Value.Keys | ForEach-Object { [string]$_ })
        [Array]::Sort($keys,[System.StringComparer]::Ordinal)
        $parts = New-Object System.Collections.ArrayList
        foreach ($key in $keys) {
            $encodedKey = ConvertTo-Json -InputObject $key -Compress
            $encodedValue = Convert-CanonicalJson -Value $Value[$key]
            [void]$parts.Add($encodedKey + ':' + $encodedValue)
        }
        return '{' + [string]::Join(',', [string[]]@($parts.ToArray())) + '}'
    }
    if (($Value -is [System.Array]) -or ($Value -is [System.Collections.IList])) {
        $parts = New-Object System.Collections.ArrayList
        foreach ($item in $Value) { [void]$parts.Add((Convert-CanonicalJson -Value $item)) }
        return '[' + [string]::Join(',', [string[]]@($parts.ToArray())) + ']'
    }
    if (($Value -is [byte]) -or ($Value -is [int16]) -or ($Value -is [int32]) -or
        ($Value -is [int64]) -or ($Value -is [uint16]) -or ($Value -is [uint32]) -or ($Value -is [uint64])) {
        return [System.Convert]::ToString($Value,[Globalization.CultureInfo]::InvariantCulture)
    }
    if ($Value -is [decimal]) { return $Value.ToString('G29',[Globalization.CultureInfo]::InvariantCulture) }
    if (($Value -is [single]) -or ($Value -is [double])) { return ([double]$Value).ToString('R',[Globalization.CultureInfo]::InvariantCulture) }
    throw 'Unsupported canonical JSON type.'
}
function Get-Sha256 {
    param([byte[]]$Bytes)
    $algorithm = [System.Security.Cryptography.SHA256]::Create()
    try { return ([Convert]::ToHexString($algorithm.ComputeHash($Bytes))).ToLowerInvariant() }
    finally { $algorithm.Dispose() }
}
function Get-GitBlobSha1 {
    param([byte[]]$Bytes)
    $header = [System.Text.Encoding]::ASCII.GetBytes('blob ' + $Bytes.Length + [char]0)
    $all = New-Object byte[] ($header.Length + $Bytes.Length)
    [Buffer]::BlockCopy($header,0,$all,0,$header.Length)
    [Buffer]::BlockCopy($Bytes,0,$all,$header.Length,$Bytes.Length)
    $algorithm = [System.Security.Cryptography.SHA1]::Create()
    try { return ([Convert]::ToHexString($algorithm.ComputeHash($all))).ToLowerInvariant() }
    finally { $algorithm.Dispose() }
}
function Invoke-GitReadOnly {
    param([string]$Root,[string[]]$Arguments)
    $output = & git -C $Root @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) { throw 'A fixed read-only Git query failed.' }
    return ([string]::Join([string][char]10,[string[]]@($output))).Trim()
}
function Read-GitBlobBytes {
    param([string]$Root,[string]$Commit,[string]$RelativePath)
    $objectId = Invoke-GitReadOnly -Root $Root -Arguments @('rev-parse',($Commit + ':' + $RelativePath))
    if ($objectId -notmatch '^[0-9a-f]{40}function Get-JsonKind {
    param([AllowNull()][object]$Value)
    if ($null -eq $Value) { return 'null' }
    if ($Value -is [string]) { return 'string' }
    if ($Value -is [bool]) { return 'boolean' }
    if (($Value -is [System.Array]) -or ($Value -is [System.Collections.IList])) { return 'array' }
    if ($Value -is [System.Collections.IDictionary]) { return 'object' }
    if (($Value -is [byte]) -or ($Value -is [int16]) -or ($Value -is [int32]) -or ($Value -is [int64]) -or
        ($Value -is [uint16]) -or ($Value -is [uint32]) -or ($Value -is [uint64])) { return 'integer' }
    if (($Value -is [single]) -or ($Value -is [double]) -or ($Value -is [decimal])) {
        if ([double]$Value -eq [Math]::Truncate([double]$Value)) { return 'integer' }
        return 'number'
    }
    return 'unknown'
}
function Add-SchemaError {
    param([System.Collections.ArrayList]$Errors,[string]$Message)
    [void]$Errors.Add($Message)
}
function Resolve-SchemaPointer {
    param([object]$Root,[string]$Reference)
    if ([string]::IsNullOrWhiteSpace($Reference) -or -not $Reference.StartsWith('#/',[System.StringComparison]::Ordinal)) {
        throw 'Only local JSON Pointer references are supported.'
    }
    $current = $Root
    foreach ($segment in ($Reference.Substring(2) -split '/')) {
        $name = $segment.Replace('~1','/').Replace('~0','~')
        if (-not (Has-Prop $current $name)) { throw 'Unresolved local JSON Pointer reference.' }
        $current = Get-Prop $current $name
    }
    return ,$current
}
function Test-SchemaVocabulary {
    param([object]$Node,[string]$Path,[System.Collections.ArrayList]$Errors)
    if ((Get-JsonKind $Node) -ne 'object') {
        Add-SchemaError $Errors ('Schema node must be an object at ' + $Path)
        return
    }
    $supported = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($keyword in @('$schema','$id','title','description','type','additionalProperties','required','properties','$defs','$ref','const','enum','format','minItems','maxItems','items','minLength','maxLength','pattern','minimum','maximum','uniqueItems','allOf','if','then')) {
        [void]$supported.Add($keyword)
    }
    foreach ($name in (Get-Names $Node)) {
        if (-not $supported.Contains($name)) { Add-SchemaError $Errors ('Unsupported schema keyword ' + $name + ' at ' + $Path) }
    }
    foreach ($containerName in @('properties','$defs')) {
        if (Has-Prop $Node $containerName) {
            $container = Get-Prop $Node $containerName
            if ((Get-JsonKind $container) -ne 'object') {
                Add-SchemaError $Errors ('Schema container must be an object at ' + $Path)
            } else {
                foreach ($name in (Get-Names $container)) {
                    Test-SchemaVocabulary (Get-Prop $container $name) ($Path + '/' + $containerName + '/' + $name) $Errors
                }
            }
        }
    }
    foreach ($containerName in @('items','additionalProperties')) {
        if (Has-Prop $Node $containerName) {
            $child = Get-Prop $Node $containerName
            if ((Get-JsonKind $child) -eq 'object') { Test-SchemaVocabulary $child ($Path + '/' + $containerName) $Errors }
        }
    }
    if (Has-Prop $Node 'allOf') {
        $index = 0
        foreach ($child in (Get-Prop $Node 'allOf')) {
            Test-SchemaVocabulary $child ($Path + '/allOf/' + $index) $Errors
            $index++
        }
    }
    foreach ($containerName in @('if','then')) {
        if (Has-Prop $Node $containerName) {
            Test-SchemaVocabulary (Get-Prop $Node $containerName) ($Path + '/' + $containerName) $Errors
        }
    }
}
function Test-SchemaNode {
    param([AllowNull()][object]$Instance,[object]$Schema,[object]$Root,[string]$Path,[System.Collections.ArrayList]$Errors)
    if ((Get-JsonKind $Schema) -ne 'object') {
        Add-SchemaError $Errors ('Invalid schema node at ' + $Path)
        return
    }
    if (Has-Prop $Schema '$ref') {
        try {
            $target = Resolve-SchemaPointer $Root ([string](Get-Prop $Schema '$ref'))
            Test-SchemaNode $Instance $target $Root $Path $Errors
        } catch { Add-SchemaError $Errors $_.Exception.Message }
    }
    if (Has-Prop $Schema 'type') {
        $expectedTypes = @(Get-Prop $Schema 'type')
        $actual = Get-JsonKind $Instance
        $matched = $false
        foreach ($expected in $expectedTypes) {
            if ([string]$expected -eq 'number' -and ($actual -eq 'integer' -or $actual -eq 'number')) { $matched = $true }
            elseif ([string]$expected -eq $actual) { $matched = $true }
        }
        if (-not $matched) {
            Add-SchemaError $Errors ('Type mismatch at ' + $Path)
            return
        }
    }
    if (Has-Prop $Schema 'const') {
        if ((Convert-CanonicalJson (Get-Prop $Schema 'const')) -cne (Convert-CanonicalJson $Instance)) {
            Add-SchemaError $Errors ('const mismatch at ' + $Path)
        }
    }
    if (Has-Prop $Schema 'enum') {
        $found = $false
        foreach ($candidate in (Get-Prop $Schema 'enum')) {
            if ((Convert-CanonicalJson $candidate) -ceq (Convert-CanonicalJson $Instance)) { $found = $true; break }
        }
        if (-not $found) { Add-SchemaError $Errors ('enum mismatch at ' + $Path) }
    }
    $kind = Get-JsonKind $Instance
    if ($kind -eq 'string') {
        $value = [string]$Instance
        if ((Has-Prop $Schema 'minLength') -and $value.Length -lt [int](Get-Prop $Schema 'minLength')) { Add-SchemaError $Errors ('minLength at ' + $Path) }
        if ((Has-Prop $Schema 'maxLength') -and $value.Length -gt [int](Get-Prop $Schema 'maxLength')) { Add-SchemaError $Errors ('maxLength at ' + $Path) }
        if (Has-Prop $Schema 'pattern') {
            try {
                $regex = [System.Text.RegularExpressions.Regex]::new([string](Get-Prop $Schema 'pattern'),[System.Text.RegularExpressions.RegexOptions]::CultureInvariant,[TimeSpan]::FromMilliseconds(250))
                if (-not $regex.IsMatch($value)) { Add-SchemaError $Errors ('pattern at ' + $Path) }
            } catch { Add-SchemaError $Errors ('invalid pattern at ' + $Path) }
        }
        if (Has-Prop $Schema 'format') {
            $format = [string](Get-Prop $Schema 'format')
            if ($format -eq 'date') {
                $dateValue = [DateTime]::MinValue
                $valid = [DateTime]::TryParseExact($value,'yyyy-MM-dd',[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::None,[ref]$dateValue)
                if (-not $valid) { Add-SchemaError $Errors ('date format at ' + $Path) }
            } elseif ($format -eq 'uri') {
                $uriValue = $null
                if (-not [Uri]::TryCreate($value,[UriKind]::Absolute,[ref]$uriValue)) { Add-SchemaError $Errors ('uri format at ' + $Path) }
            } else { Add-SchemaError $Errors ('unsupported format ' + $format + ' at ' + $Path) }
        }
    }
    if ($kind -eq 'integer' -or $kind -eq 'number') {
        $number = [double]$Instance
        if ((Has-Prop $Schema 'minimum') -and $number -lt [double](Get-Prop $Schema 'minimum')) { Add-SchemaError $Errors ('minimum at ' + $Path) }
        if ((Has-Prop $Schema 'maximum') -and $number -gt [double](Get-Prop $Schema 'maximum')) { Add-SchemaError $Errors ('maximum at ' + $Path) }
    }
    if ($kind -eq 'array') {
        $count = $Instance.Count
        if ((Has-Prop $Schema 'minItems') -and $count -lt [int](Get-Prop $Schema 'minItems')) { Add-SchemaError $Errors ('minItems at ' + $Path) }
        if ((Has-Prop $Schema 'maxItems') -and $count -gt [int](Get-Prop $Schema 'maxItems')) { Add-SchemaError $Errors ('maxItems at ' + $Path) }
        if ((Get-Prop $Schema 'uniqueItems' $false) -eq $true) {
            $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
            foreach ($item in $Instance) {
                $key = Convert-CanonicalJson $item
                if (-not $seen.Add($key)) { Add-SchemaError $Errors ('uniqueItems at ' + $Path) }
            }
        }
        if (Has-Prop $Schema 'items') {
            for ($i = 0; $i -lt $count; $i++) {
                Test-SchemaNode $Instance[$i] (Get-Prop $Schema 'items') $Root ($Path + '[' + $i + ']') $Errors
            }
        }
    }
    if ($kind -eq 'object') {
        if (Has-Prop $Schema 'required') {
            foreach ($name in (Get-Prop $Schema 'required')) {
                if (-not (Has-Prop $Instance ([string]$name))) { Add-SchemaError $Errors ('required at ' + $Path) }
            }
        }
        $properties = Get-Prop $Schema 'properties'
        $known = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        foreach ($name in (Get-Names $properties)) {
            [void]$known.Add($name)
            if (Has-Prop $Instance $name) {
                Test-SchemaNode (Get-Prop $Instance $name) (Get-Prop $properties $name) $Root ($Path + '/' + $name) $Errors
            }
        }
        if (Has-Prop $Schema 'additionalProperties') {
            $additional = Get-Prop $Schema 'additionalProperties'
            foreach ($name in (Get-Names $Instance)) {
                if (-not $known.Contains($name)) {
                    if ($additional -is [bool]) {
                        if (-not $additional) { Add-SchemaError $Errors ('additionalProperties at ' + $Path) }
                    } else {
                        Test-SchemaNode (Get-Prop $Instance $name) $additional $Root ($Path + '/' + $name) $Errors
                    }
                }
            }
        }
    }
    if (Has-Prop $Schema 'allOf') {
        foreach ($subSchema in (Get-Prop $Schema 'allOf')) { Test-SchemaNode $Instance $subSchema $Root $Path $Errors }
    }
    if (Has-Prop $Schema 'if') {
        $probe = New-Object System.Collections.ArrayList
        Test-SchemaNode $Instance (Get-Prop $Schema 'if') $Root $Path $probe
        if ($probe.Count -eq 0 -and (Has-Prop $Schema 'then')) {
            Test-SchemaNode $Instance (Get-Prop $Schema 'then') $Root $Path $Errors
        }
    }
}
function Test-IndependentSchema {
    param([AllowNull()][object]$Instance,[object]$Schema)
    $errors = New-Object System.Collections.ArrayList
    Test-SchemaVocabulary $Schema '$' $errors
    if ($errors.Count -eq 0) { Test-SchemaNode $Instance $Schema $Schema '$' $errors }
    return [pscustomobject]@{ valid=($errors.Count -eq 0); errors=@($errors.ToArray()) }
}
function Test-SchemaCorpus {
    $cases = New-Object System.Collections.ArrayList
    [void]$cases.Add([pscustomobject]@{name='ref pass';instance='3';schema='{"$defs":{"v":{"type":"integer","minimum":1}},"$ref":"#/$defs/v"}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='ref fail';instance='0';schema='{"$defs":{"v":{"type":"integer","minimum":1}},"$ref":"#/$defs/v"}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='unresolved ref';instance='1';schema='{"$ref":"#/$defs/missing"}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='unsupported keyword';instance='{"a":1}';schema='{"type":"object","unevaluatedProperties":false}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='integer pass';instance='2';schema='{"type":"integer"}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='integer fail';instance='"2"';schema='{"type":"integer"}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='number accepts integer';instance='2';schema='{"type":"number"}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='const pass';instance='"red"';schema='{"const":"red"}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='const fail';instance='"blue"';schema='{"const":"red"}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='enum pass';instance='"b"';schema='{"enum":["a","b"]}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='enum fail';instance='"c"';schema='{"enum":["a","b"]}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='required pass';instance='{"id":"x"}';schema='{"type":"object","required":["id"]}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='required fail';instance='{"name":"x"}';schema='{"type":"object","required":["id"]}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='additional false pass';instance='{"id":"x"}';schema='{"type":"object","properties":{"id":{"type":"string"}},"additionalProperties":false}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='additional false fail';instance='{"id":"x","extra":1}';schema='{"type":"object","properties":{"id":{"type":"string"}},"additionalProperties":false}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='additional schema pass';instance='{"extra":3}';schema='{"type":"object","additionalProperties":{"type":"integer"}}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='additional schema fail';instance='{"extra":"3"}';schema='{"type":"object","additionalProperties":{"type":"integer"}}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='allOf pass';instance='5';schema='{"allOf":[{"type":"integer"},{"minimum":1},{"maximum":8}]}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='allOf fail';instance='9';schema='{"allOf":[{"type":"integer"},{"minimum":1},{"maximum":8}]}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='if then pass';instance='{"kind":"A","value":3}';schema='{"if":{"properties":{"kind":{"const":"A"}}},"then":{"required":["value"]}}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='if then fail';instance='{"kind":"A"}';schema='{"if":{"properties":{"kind":{"const":"A"}}},"then":{"required":["value"]}}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='if nonmatching';instance='{"kind":"B"}';schema='{"if":{"properties":{"kind":{"const":"A"}}},"then":{"required":["value"]}}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='string bounds pass';instance='"abc"';schema='{"type":"string","minLength":2,"maxLength":4}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='string bounds fail';instance='"a"';schema='{"type":"string","minLength":2}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='pattern pass';instance='"AB12"';schema='{"type":"string","pattern":"^[A-Z]{2}[0-9]{2}$"}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='pattern fail';instance='"ab12"';schema='{"type":"string","pattern":"^[A-Z]{2}[0-9]{2}$"}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='date pass';instance='"2026-12-12"';schema='{"type":"string","format":"date"}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='date fail';instance='"2026-02-30"';schema='{"type":"string","format":"date"}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='uri pass';instance='"https://sharnou.dev/"';schema='{"type":"string","format":"uri"}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='uri fail';instance='"/local/path"';schema='{"type":"string","format":"uri"}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='format fail closed';instance='"x"';schema='{"type":"string","format":"email"}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='minimum pass';instance='2';schema='{"type":"number","minimum":1,"maximum":3}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='maximum fail';instance='4';schema='{"type":"number","maximum":3}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='array bounds pass';instance='[1,2]';schema='{"type":"array","minItems":1,"maxItems":2}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='array bounds fail';instance='[]';schema='{"type":"array","minItems":1}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='unique pass';instance='[1,2]';schema='{"type":"array","uniqueItems":true}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='unique fail';instance='[1,1]';schema='{"type":"array","uniqueItems":true}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='items pass';instance='[1,2]';schema='{"type":"array","items":{"type":"integer"}}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='items fail';instance='[1,"2"]';schema='{"type":"array","items":{"type":"integer"}}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='case keyword fail';instance='"x"';schema='{"TYPE":"string"}';valid=$false})
    $passed = 0
    $failures = New-Object System.Collections.ArrayList
    foreach ($case in $cases) {
        try {
            $instanceValue = Read-StrictJsonBytes -Bytes ([System.Text.Encoding]::UTF8.GetBytes($case.instance))
            $schemaValue = Read-StrictJsonBytes -Bytes ([System.Text.Encoding]::UTF8.GetBytes($case.schema))
            $result = Test-IndependentSchema $instanceValue $schemaValue
            if ([bool]$result.valid -eq [bool]$case.valid) { $passed++ } else { [void]$failures.Add($case.name) }
        } catch {
            [void]$failures.Add($case.name)
        }
    }
    return [pscustomobject]@{passed=$passed;failed=@($failures.ToArray());total=$cases.Count}
}

function Test-StrictReaderCorpus {
    $tests = @(
        [pscustomobject]@{name='duplicate exact';json=[string]::new([char[]](123,34,107,34,58,49,44,34,107,34,58,50,125));reject=$true},
        [pscustomobject]@{name='duplicate escaped';json=[string]::new([char[]](123,34,107,101,121,34,58,49,44,34,92,117,48,48,54,98,101,121,34,58,50,125));reject=$true},
        [pscustomobject]@{name='comment';json=[string]::new([char[]](123,34,118,34,58,49,47,42,120,42,47,125));reject=$true},
        [pscustomobject]@{name='trailing comma';json=[string]::new([char[]](123,34,118,34,58,49,44,125));reject=$true},
        [pscustomobject]@{name='case distinct';json=[string]::new([char[]](123,34,65,34,58,49,44,34,97,34,58,50,125));reject=$false},
        [pscustomobject]@{name='empty array';json='[]';reject=$false},
        [pscustomobject]@{name='single array';json='[1]';reject=$false},
        [pscustomobject]@{name='many array';json='[1,2,3]';reject=$false}
    )
    $passed = 0
    $failed = New-Object System.Collections.ArrayList
    foreach ($test in $tests) {
        $rejected = $false
        $value = $null
        try { $value = Read-StrictJsonBytes -Bytes ([System.Text.Encoding]::UTF8.GetBytes($test.json)) }
        catch { $rejected = $true }
        if ($rejected -eq $test.reject) { $passed++ } else { [void]$failed.Add($test.name) }
    }
    foreach ($bytes in @([byte[]](195,40),[byte[]](239,187,191,123,125))) {
        $rejected = $false
        try { $null = Read-StrictJsonBytes -Bytes $bytes } catch { $rejected = $true }
        if ($rejected) { $passed++ } else { [void]$failed.Add('invalid UTF-8 or BOM') }
    }
    return [pscustomobject]@{passed=$passed;failed=@($failed.ToArray());total=($tests.Count+2)}
}

$inputRoot = [System.IO.Path]::GetFullPath($env:DGA02R_INPUT_ROOT)
$candidateRoot = [System.IO.Path]::GetFullPath($env:DGA02R_CANDIDATE_ROOT)
$gfxRoot = [System.IO.Path]::GetFullPath($env:DGA02R_GFX_ROOT)
$manifest = Read-StrictJsonFile -Path (Join-Path $inputRoot 'review-inputs.json') -MaximumBytes 1048576
$reviewerPath = $MyInvocation.MyCommand.Path
$reviewerRoot = [System.IO.Path]::GetFullPath($env:DGA02R_REVIEWER_ROOT)
$reviewerRelativePath = 'Tools/DGA02R/Review2.ps1'
$reviewerBlobData = Read-GitBlobBytes -Root $reviewerRoot -Commit ([string]$env:DGA02R_REVIEWER_COMMIT_SHA) -RelativePath $reviewerRelativePath
$reviewerSha = Get-Sha256 -Bytes $reviewerBlobData.bytes
$reviewerBlob = [string]$reviewerBlobData.objectId
$reviewerWorkingTreeBlob = Get-WorkingTreeBlobId -Root $reviewerRoot -RelativePath $reviewerRelativePath -FullPath $reviewerPath
if ($reviewerWorkingTreeBlob -cne $reviewerBlob) { throw 'Reviewer working tree source differs from its immutable reviewer commit blob.' }

$targetSha = [string](Get-Prop $manifest 'targetHeadSha' '')
$baseSha = [string](Get-Prop $manifest 'baseSha' '')
$actualHead = Invoke-GitReadOnly -Root $candidateRoot -Arguments @('rev-parse','HEAD')
$mergeBase = Invoke-GitReadOnly -Root $candidateRoot -Arguments @('merge-base',$baseSha,$targetSha)
$changedRaw = Invoke-GitReadOnly -Root $candidateRoot -Arguments @('diff','--name-only',($baseSha + '...' + $targetSha))
$actualPaths = @($changedRaw -split [string][char]10 | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
$expectedPaths = @((Get-Prop $manifest 'expectedChangedFiles' @()))
[Array]::Sort($actualPaths,[System.StringComparer]::Ordinal)
[Array]::Sort($expectedPaths,[System.StringComparer]::Ordinal)
$pathsValid = ([string]::Join([string][char]10,[string[]]$actualPaths) -ceq [string]::Join([string][char]10,[string[]]$expectedPaths))
$sourceValid = ($actualHead -ceq $targetSha) -and ($mergeBase -ceq $baseSha) -and $pathsValid
$blobResults = New-Object System.Collections.ArrayList
$sourceBlobs = @(Get-Prop $manifest 'sourceBlobs' @())
foreach ($record in $sourceBlobs) {
    $relative = [string](Get-Prop $record 'path' '')
    $expectedBlob = [string](Get-Prop $record 'gitBlobSha1' '')
    $fullPath = Join-Path $candidateRoot ($relative.Replace('/',[System.IO.Path]::DirectorySeparatorChar))
    if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
        $sourceValid = $false
        Add-Finding 'SRC-MISSING' 'BLOCKER' 'A pinned candidate source file is missing.'
        continue
    }
    $blobData = Read-GitBlobBytes -Root $candidateRoot -Commit $targetSha -RelativePath $relative
    $workingTreeBytes = [System.IO.File]::ReadAllBytes($fullPath)
    $workingTreeBlob = Get-WorkingTreeBlobId -Root $candidateRoot -RelativePath $relative -FullPath $fullPath
    $blobSha = [string]$blobData.objectId
    $sha256 = Get-Sha256 -Bytes $blobData.bytes
    $matches = ($blobSha -ceq $expectedBlob) -and ($workingTreeBlob -ceq $blobSha)
    if (-not $matches) {
        $sourceValid = $false
        Add-Finding 'SRC-BLOB' 'BLOCKER' 'A candidate source Git object or normalized checkout does not match the immutable input manifest.'
    }
    [void]$blobResults.Add([pscustomobject]@{
        path=$relative
        gitBlobSha1=$blobSha
        sha256=$sha256
        byteLength=$blobData.bytes.Length
        workingTreeSha256=(Get-Sha256 -Bytes $workingTreeBytes)
        workingTreeGitBlobSha1=$workingTreeBlob
        matches=$matches
    })
}
$sourceDisposition = 'REVISE'
if ($sourceValid -and $blobResults.Count -eq $sourceBlobs.Count) { $sourceDisposition = 'ACCEPT' }
Add-Claim 'SRC-IDENTITY' $sourceDisposition 'Target head and all changed file Git blob identities were recomputed from immutable checked-out bytes.' ''

$scriptPaths = @('Tools/DevAgent/EcosystemCampaign.psm1','Tools/DevAgent/Invoke-EcosystemCampaign.ps1','Tests/Test-EcosystemCampaign.ps1')
$forbidden = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($name in @('Start-Process','Invoke-Expression','Invoke-WebRequest','Invoke-RestMethod','Start-Job','Start-ThreadJob','Start-BitsTransfer','Add-Type')) { [void]$forbidden.Add($name) }
$syntaxValid = $true
$boundaryValid = $true
$moduleText = ''
$testText = ''
$astResults = New-Object System.Collections.ArrayList
foreach ($relative in $scriptPaths) {
    $fullPath = Join-Path $candidateRoot ($relative.Replace('/',[System.IO.Path]::DirectorySeparatorChar))
    $text = [System.IO.File]::ReadAllText($fullPath,[System.Text.UTF8Encoding]::new($false,$true))
    if ($relative -ceq 'Tools/DevAgent/EcosystemCampaign.psm1') { $moduleText = $text }
    if ($relative -ceq 'Tests/Test-EcosystemCampaign.ps1') { $testText = $text }
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($fullPath,[ref]$tokens,[ref]$errors)
    $parseCount = @($errors).Count
    if ($parseCount -gt 0) { $syntaxValid = $false; Add-Finding 'PS-SYNTAX' 'BLOCKER' 'A candidate PowerShell file contains syntax errors.' }
    $commands = $ast.FindAll({param($node) $node -is [System.Management.Automation.Language.CommandAst]},$true)
    foreach ($command in $commands) {
        $name = $command.GetCommandName()
        if ($null -ne $name -and $forbidden.Contains($name)) {
            $boundaryValid = $false
            Add-Finding 'SEC-COMMAND' 'BLOCKER' 'A restricted process, network or dynamic execution command was found.'
        }
    }
    $types = $ast.FindAll({param($node) $node -is [System.Management.Automation.Language.TypeExpressionAst]},$true)
    foreach ($type in $types) {
        if ([string]$type.TypeName.FullName -match '(System\.Diagnostics\.Process|System\.Net\.|System\.Runtime\.InteropServices\.Marshal)') {
            $boundaryValid = $false
            Add-Finding 'SEC-TYPE' 'BLOCKER' 'A restricted process or network type reference was found.'
        }
    }
    [void]$astResults.Add([pscustomobject]@{path=$relative;parseErrors=$parseCount;commands=$commands.Count})
}
$syntaxDisposition = 'REVISE'
if ($syntaxValid) { $syntaxDisposition = 'ACCEPT' }
Add-Claim 'PS-SYNTAX' $syntaxDisposition 'Candidate PowerShell files were parsed as AST data and were not imported or executed.' ''
$boundaryDisposition = 'REVISE'
if ($boundaryValid) { $boundaryDisposition = 'ACCEPT' }
Add-Claim 'EXECUTION-BOUNDARY' $boundaryDisposition 'Candidate command and type ASTs were scanned for process, shell, network and native entry points.' 'Static analysis cannot prove absence of all obfuscated behavior.'

$strictSource = $moduleText.Contains('System.Text.Json.JsonDocument') -and
    $moduleText.Contains('JsonCommentHandling]::Disallow') -and
    $moduleText.Contains('AllowTrailingCommas = $false')
$strictTests = $testText.Contains('reject exact duplicate JSON property names') -and
    $testText.Contains('Unicode escape') -and
    $testText.Contains('case-distinct JSON member names') -and
    $testText.Contains('reject non-standard JSON comments') -and
    $testText.Contains('reject non-standard JSON trailing commas')

$evidenceStart = $moduleText.IndexOf('function Test-EcosystemEvidenceObject {',[System.StringComparison]::Ordinal)
$evidenceEnd = $moduleText.IndexOf('function Test-EcosystemCampaignObject {',[System.StringComparison]::Ordinal)
$evidenceSource = ''
if ($evidenceStart -ge 0 -and $evidenceEnd -gt $evidenceStart) {
    $evidenceSource = $moduleText.Substring($evidenceStart,$evidenceEnd - $evidenceStart)
}
$evidenceImplementationChecks = [ordered]@{
    verifiesRawPrSnapshot = $evidenceSource.Contains('Get-EcoVerifiedApiSnapshot -Snapshot $ReferenceSnapshot')
    verifiesRawWorkflowSnapshot = $evidenceSource.Contains('Get-EcoVerifiedApiSnapshot -Snapshot $WorkflowSnapshot')
    validatesRepositoryAndPullRequest = $evidenceSource.Contains("Evidence repository identity mismatch.") -and $evidenceSource.Contains("Evidence PR number mismatch.")
    bindsExactHeadAndBase = $evidenceSource.Contains('referenceHeadSha') -and $evidenceSource.Contains('referenceBaseSha') -and $evidenceSource.Contains('testedHeadSha')
    bindsWorkflowIdAsInt64 = $evidenceSource.Contains("[long](Get-EcoProperty $Evidence 'workflowRunId' 0)")
    bindsWorkflowHeadAndBranch = $evidenceSource.Contains('runHeadSha') -and $evidenceSource.Contains('runHeadBranch') -and $evidenceSource.Contains('head_repository')
    validatesArtifactSha256 = $evidenceSource.Contains('verifiedSha256') -and $evidenceSource.Contains('RequiredArtifacts')
    requiresHeadBoundIndependentReview = $evidenceSource.Contains('reviewedHeadSha') -and $evidenceSource.Contains('reportSha256') -and $evidenceSource.Contains('verifiedReportSha256')
    refusesSelfReportedOwnerPromotion = $evidenceSource.Contains("status = 'OWNER_REVIEW'") -and $evidenceSource.Contains('Never promote') -and $evidenceSource.Contains('ownerAcceptancePending')
    marksNetworkRetrievalBoundary = $evidenceSource.Contains("sourceRetrievalPerformed='NO_NETWORK_READS_IN_DGA_0_2'")
}
$evidenceTestLabels = @(
    'validate technical PR/workflow evidence but retain OWNER_REVIEW until review and owner API provenance are verified',
    'reject absent independent review',
    'technical pass without owner acceptance remains OWNER_REVIEW',
    'owner acceptance attached to a different head cannot qualify the current head',
    'technical evidence alone yields OWNER_REVIEW, never ACCEPTED',
    'reject workflow run whose exact head differs from the PR API head',
    'missing independent PR API response snapshot never qualifies evidence',
    'missing independent workflow API response remains INCONCLUSIVE'
)
$evidenceTestChecks = [ordered]@{}
foreach ($label in $evidenceTestLabels) { $evidenceTestChecks[$label] = $testText.Contains($label) }
$evidenceTrustValid = ($evidenceImplementationChecks.Values -notcontains $false) -and ($evidenceTestChecks.Values -notcontains $false)
$parserCorpus = Test-StrictReaderCorpus
$parserValid = ($parserCorpus.failed.Count -eq 0 -and $parserCorpus.passed -eq $parserCorpus.total)
$parserDisposition = 'REVISE'
if ($strictSource -and $strictTests -and $parserValid) { $parserDisposition = 'ACCEPT' }
Add-Claim 'STRICT-JSON' $parserDisposition ('Independent strict JSON corpus passed ' + $parserCorpus.passed + ' of ' + $parserCorpus.total + ' cases.') 'Candidate parser code is not imported or executed by reviewer.'

$evidenceDisposition = 'REVISE'
if ($evidenceTrustValid) { $evidenceDisposition = 'ACCEPT' }
Add-Claim 'EVIDENCE-TRUST' $evidenceDisposition 'Independently checked candidate evidence validator source predicates and adversarial assertions for exact repository/PR/head/workflow/artifact bindings, self-reported-review rejection and owner non-promotion.' 'Candidate evidence functions were inspected as source and not executed by the reviewer.'

$schemaCorpus = Test-SchemaCorpus
$schemaValid = ($schemaCorpus.failed.Count -eq 0 -and $schemaCorpus.passed -eq $schemaCorpus.total)
$schemaDisposition = 'REVISE'
if ($schemaValid) { $schemaDisposition = 'ACCEPT' }
Add-Claim 'SCHEMA-SUBSET' $schemaDisposition ('Independent schema semantic corpus passed ' + $schemaCorpus.passed + ' of ' + $schemaCorpus.total + ' cases.') 'This does not represent official JSON Schema 2020-12 meta-schema execution or complete standards conformance.'

$campaign = Read-StrictJsonFile -Path (Join-Path $candidateRoot 'Projects/DevAgent/EcosystemCampaign.v1.json')
$nodes = New-Object System.Collections.ArrayList
foreach ($node in (Get-Prop $campaign 'milestones' @())) {
    [void]$nodes.Add([pscustomobject]@{id=[string](Get-Prop $node 'id');dependencies=@(Get-Prop $node 'dependsOn' @());scope='DGA'})
}
$adapterCounts = [System.Collections.Generic.Dictionary[string,int]]::new([System.StringComparer]::Ordinal)
foreach ($adapter in (Get-Prop $campaign 'workloadAdapters' @())) {
    $adapterId = [string](Get-Prop $adapter 'adapterId')
    $snapshot = Get-Prop $adapter 'sourceManifestSnapshot'
    if ($adapterId -ceq 'gfx-campaign-v1' -and $null -ne $snapshot) { $workloadNodes = @(Get-Prop $snapshot 'milestones' @()) }
    else { $workloadNodes = @(Get-Prop $adapter 'milestones' @()) }
    $adapterCounts[$adapterId] = $workloadNodes.Count
    foreach ($node in $workloadNodes) {
        [void]$nodes.Add([pscustomobject]@{id=[string](Get-Prop $node 'id');dependencies=@(Get-Prop $node 'dependsOn' @());scope=$adapterId})
    }
}
$index = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
$indegree = [System.Collections.Generic.Dictionary[string,int]]::new([System.StringComparer]::Ordinal)
$outgoing = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
$dagValid = $true
foreach ($node in $nodes) {
    if ([string]::IsNullOrWhiteSpace($node.id) -or $index.ContainsKey($node.id)) {
        $dagValid = $false
        Add-Finding 'DAG-ID' 'BLOCKER' 'Empty or duplicate ordinal milestone ID.'
        continue
    }
    $index.Add($node.id,$node)
    $indegree.Add($node.id,0)
    $outgoing.Add($node.id,(New-Object System.Collections.ArrayList))
}
foreach ($node in $nodes) {
    if (-not $index.ContainsKey($node.id)) { continue }
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($dependency in $node.dependencies) {
        if (-not $seen.Add([string]$dependency) -or [string]$dependency -ceq $node.id -or -not $index.ContainsKey([string]$dependency)) {
            $dagValid = $false
            Add-Finding 'DAG-EDGE' 'BLOCKER' 'Duplicate, self or dangling dependency edge.'
            continue
        }
        $indegree[$node.id] = $indegree[$node.id] + 1
        [void]$outgoing[[string]$dependency].Add($node.id)
    }
}
$ready = New-Object System.Collections.ArrayList
foreach ($id in $indegree.Keys) { if ($indegree[$id] -eq 0) { [void]$ready.Add($id) } }
$order = New-Object System.Collections.ArrayList
while ($ready.Count -gt 0) {
    $readyItems = [string[]]@($ready.ToArray())
    [Array]::Sort($readyItems,[System.StringComparer]::Ordinal)
    $id = $readyItems[0]
    [void]$ready.Remove($id)
    [void]$order.Add($id)
    foreach ($child in $outgoing[$id]) {
        $indegree[$child] = $indegree[$child] - 1
        if ($indegree[$child] -eq 0) { [void]$ready.Add($child) }
    }
}
if ($order.Count -ne $nodes.Count) { $dagValid = $false; Add-Finding 'DAG-CYCLE' 'BLOCKER' 'Dependency cycle found.' }
$dgaCount = @($nodes | Where-Object { $_.scope -ceq 'DGA' }).Count
$countsValid = ($nodes.Count -eq 34 -and $dgaCount -eq 11 -and
    $adapterCounts['gfx-campaign-v1'] -eq 11 -and
    $adapterCounts['pixel-art-engine-v1'] -eq 6 -and
    $adapterCounts['hybrid-25d-engine-v1'] -eq 6)
if (-not $countsValid) { $dagValid = $false; Add-Finding 'DAG-COUNT' 'BLOCKER' 'The retained combined graph counts do not match.' }
$dagDisposition = 'REVISE'
if ($dagValid) { $dagDisposition = 'ACCEPT' }
Add-Claim 'DAG-PLAN' $dagDisposition 'The complete multi-workload DAG was reconstructed with ordinal identity and independently topologically sorted.' ''

$gfxAdapter = @((Get-Prop $campaign 'workloadAdapters' @()) | Where-Object { (Get-Prop $_ 'adapterId') -ceq 'gfx-campaign-v1' }) | Select-Object -First 1
$gfxManifestBytes = [System.IO.File]::ReadAllBytes((Join-Path $gfxRoot 'Projects/DevAgent/GfxCampaign.v1.json'))
$gfxSchemaBytes = [System.IO.File]::ReadAllBytes((Join-Path $gfxRoot 'Schemas/DevAgent/GfxCampaign.v1.schema.json'))
$gfxCommitSha = [string](Get-Prop $manifest 'gfxSourceHeadSha' '')
$gfxManifestObject = Read-GitBlobBytes -Root $gfxRoot -Commit $gfxCommitSha -RelativePath 'Projects/DevAgent/GfxCampaign.v1.json'
$gfxSchemaObject = Read-GitBlobBytes -Root $gfxRoot -Commit $gfxCommitSha -RelativePath 'Schemas/DevAgent/GfxCampaign.v1.schema.json'
$gfxManifestBytes = [byte[]]$gfxManifestObject.bytes
$gfxSchemaBytes = [byte[]]$gfxSchemaObject.bytes
$gfxManifest = Read-StrictJsonBytes -Bytes $gfxManifestBytes
$gfxSchema = Read-StrictJsonBytes -Bytes $gfxSchemaBytes
$manifestBlob = Get-GitBlobSha1 $gfxManifestBytes
$schemaBlob = Get-GitBlobSha1 $gfxSchemaBytes
$gfxValid = ((Convert-CanonicalJson $gfxManifest) -ceq (Convert-CanonicalJson (Get-Prop $gfxAdapter 'sourceManifestSnapshot'))) -and
    ((Convert-CanonicalJson $gfxSchema) -ceq (Convert-CanonicalJson (Get-Prop $gfxAdapter 'sourceSchemaSnapshot'))) -and
    ($manifestBlob -ceq [string](Get-Prop $gfxAdapter 'sourceGitBlobSha')) -and
    ($schemaBlob -ceq [string](Get-Prop $gfxAdapter 'sourceSchemaGitBlobSha'))
$gfxDisposition = 'REVISE'
if ($gfxValid) { $gfxDisposition = 'ACCEPT' }
Add-Claim 'GFX-ADAPTER' $gfxDisposition 'Pinned graphics manifest and schema bytes were rehashed and compared against embedded adapter snapshots.' 'Live graphics source refetch was not run.'

$zipPath = Join-Path $inputRoot ([string](Get-Prop $manifest 'artifactZipName'))
$zipBytes = [System.IO.File]::ReadAllBytes($zipPath)
$zipSha = Get-Sha256 $zipBytes
$zipMatches = ($zipSha -ceq [string](Get-Prop $manifest 'artifactSha256'))
if (-not $zipMatches) { Add-Finding 'ZIP-HASH' 'BLOCKER' 'Actual artifact ZIP SHA-256 differs from pinned expected hash.' }
$memory = [System.IO.MemoryStream]::new($zipBytes)
$archive = [System.IO.Compression.ZipArchive]::new($memory,[System.IO.Compression.ZipArchiveMode]::Read,$false)
$memberHashes = New-Object System.Collections.ArrayList
$documents = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
try {
    foreach ($entry in $archive.Entries) {
        $part = New-Object System.IO.MemoryStream
        $stream = $entry.Open()
        try { $stream.CopyTo($part) } finally { $stream.Dispose() }
        $bytes = $part.ToArray()
        $part.Dispose()
        [void]$memberHashes.Add([pscustomobject]@{name=$entry.FullName;length=$bytes.Length;sha256=(Get-Sha256 $bytes)})
        if ($entry.FullName.EndsWith('.json',[System.StringComparison]::OrdinalIgnoreCase)) {
            $documents.Add($entry.FullName,(Read-StrictJsonBytes -Bytes $bytes))
        }
    }
} finally { $archive.Dispose(); $memory.Dispose() }
$summaryName = 'DGA-0.2-TestSummary.json'
$bundleName = 'DGA-0.2-TestEvidenceBundle.json'
$reportName = 'DGA-0.2-CampaignReport.json'
$hasMembers = $documents.ContainsKey($summaryName) -and $documents.ContainsKey($bundleName) -and $documents.ContainsKey($reportName)
$summary = $null
$campaignReport = $null
$acceptedCount = -1
$memberInventoryValid = $false
$expectedMemberHashes = Get-Prop $manifest 'artifactMembers'
$expectedMemberNames = @(Get-Names $expectedMemberHashes)
$actualMemberNames = @($memberHashes.ToArray() | ForEach-Object { [string]$_.name })
$memberInventoryValid = ($actualMemberNames.Count -eq $expectedMemberNames.Count)
foreach ($memberName in $expectedMemberNames) {
    $actual = @($memberHashes.ToArray() | Where-Object { $_.name -ceq $memberName })
    $expectedHash = [string](Get-Prop $expectedMemberHashes $memberName '')
    if ($actual.Count -ne 1 -or $actual[0].sha256 -cne $expectedHash) { $memberInventoryValid = $false }
}
foreach ($memberName in $actualMemberNames) {
    if ($expectedMemberNames -cnotcontains $memberName) { $memberInventoryValid = $false }
}
$summary = $null
$campaignReport = $null
$acceptedCount = -1
$artifactValid = $false
$testSummaryValid = $false
if ($hasMembers) {
    $summary = $documents[$summaryName]
    $campaignReport = $documents[$reportName]
    $passed = [int](Get-Prop $summary 'passed' 0)
    $failed = [int](Get-Prop $summary 'failed' -1)
    $total = [int](Get-Prop $summary 'total' 0)
    $candidateHead = [string](Get-Prop $summary 'candidateHeadSha' '')
    $plan = Get-Prop $campaignReport 'plan'
    $acceptedCount = @((Get-Prop $plan 'acceptedMilestones' @())).Count
    $testSummaryValid = $passed -gt 0 -and $failed -eq 0 -and $total -eq $passed -and
        ((Get-Prop $summary 'result') -ceq 'PASS') -and ($candidateHead -ceq $targetSha)
    $artifactValid = $zipMatches -and $memberInventoryValid -and $testSummaryValid -and
        ((Get-Prop $campaignReport 'valid') -eq $true) -and
        ((Get-Prop $campaignReport 'executionState') -ceq 'DISABLED') -and ($acceptedCount -eq 0)
}
if (-not $memberInventoryValid) { Add-Finding 'ZIP-MEMBERS' 'BLOCKER' 'Actual ZIP member set or one or more member SHA-256 digests differ from the independently pinned manifest.' }
if (-not $artifactValid) { Add-Finding 'ZIP-CONTENT' 'BLOCKER' 'Artifact test summary/report failed exact-head integrity checks.' }

$runPath = Join-Path $inputRoot 'workflow-run.json'
$artifactApiPath = Join-Path $inputRoot 'workflow-artifact.json'
$pullRequestApiPath = Join-Path $inputRoot 'workflow-pull-request.json'
$runRecord = Read-StrictJsonFile -Path $runPath -MaximumBytes 1048576
$artifactResponse = Read-StrictJsonFile -Path $artifactApiPath -MaximumBytes 1048576
$pullRequestApi = Read-StrictJsonFile -Path $pullRequestApiPath -MaximumBytes 2097152
$artifactRows = @((Get-Prop $artifactResponse 'artifacts' @()))
$runPullRequests = @((Get-Prop $runRecord 'pull_requests' @()))
$artifactRecord = if ($artifactRows.Count -eq 1) { $artifactRows[0] } else { $null }
$runPullRequestRecord = if ($runPullRequests.Count -eq 1) { $runPullRequests[0] } else { $null }
$runHead = [string](Get-Prop $runRecord 'head_sha' '')
$runPrHead = [string](Get-Prop (Get-Prop $runPullRequestRecord 'head') 'sha' '')
$runPrBase = [string](Get-Prop (Get-Prop $runPullRequestRecord 'base') 'sha' '')
$artifactWorkflow = Get-Prop $artifactRecord 'workflow_run'
$prApiHead = Get-Prop $pullRequestApi 'head'
$prApiBase = Get-Prop $pullRequestApi 'base'
$prApiValid = ([int](Get-Prop $pullRequestApi 'number' 0) -eq [int](Get-Prop $manifest 'pullRequest' 0)) -and
    ((Get-Prop $pullRequestApi 'state') -ceq 'open') -and
    ((Get-Prop $pullRequestApi 'draft') -eq $true) -and
    ((Get-Prop $pullRequestApi 'merged') -eq $false) -and
    ((Get-Prop $prApiHead 'sha') -ceq $targetSha) -and
    ((Get-Prop $prApiBase 'sha') -ceq $baseSha)
if (-not $prApiValid) { Add-Finding 'PR-STATE' 'BLOCKER' 'Live PR API state is not OPEN / DRAFT / UNMERGED at the pinned exact head and base.' }
$apiValid = ($runHead -ceq $targetSha) -and ($runPrHead -ceq $targetSha) -and ($runPrBase -ceq $baseSha) -and
    ((Get-Prop $runRecord 'status') -ceq 'completed') -and
    ((Get-Prop $runRecord 'conclusion') -ceq 'success') -and
    ([long](Get-Prop $runRecord 'id' 0) -eq [long](Get-Prop $manifest 'workflowRunId' 0)) -and
    ([long](Get-Prop $artifactRecord 'id' 0) -eq [long](Get-Prop $manifest 'artifactId' 0)) -and
    ((Get-Prop $artifactRecord 'digest') -ceq ('sha256:' + $zipSha)) -and
    ([long](Get-Prop $artifactWorkflow 'id' 0) -eq [long](Get-Prop $manifest 'workflowRunId' 0)) -and
    ((Get-Prop $artifactWorkflow 'head_sha') -ceq $targetSha)
if (-not $apiValid) { Add-Finding 'API-BINDING' 'BLOCKER' 'Read-only Actions run or artifact API data is not bound to the exact target.' }
$artifactDisposition = 'REVISE'
if ($artifactValid -and $apiValid) { $artifactDisposition = 'ACCEPT' }
Add-Claim 'WINDOWS-CI-ARTIFACT' $artifactDisposition 'Actual workflow artifact ZIP bytes and directly fetched read-only Actions run and artifact metadata were independently checked.' ''
$prDisposition = 'REVISE'
if ($prApiValid) { $prDisposition = 'ACCEPT' }
Add-Claim 'PR-STATE' $prDisposition 'Live pull-request API response independently confirms exact-head OPEN / DRAFT / UNMERGED state.' ''

Add-Claim 'JSON-SCHEMA-2020-12-META' 'DEFER' 'The declared supported keyword subset was independently exercised.' 'Official JSON Schema 2020-12 meta-schema execution was not run.'
Add-Claim 'LIVE-GFX-RETRIEVAL' 'DEFER' 'Pinned graphics source files were compared to adapter snapshots.' 'Live HTTP graphics source refetch was not run.'
Add-Claim 'PRODUCT-RUNTIME-GPU' 'EXCLUDE' 'DGA-0.2 scope is campaign validation and evidence planning only.' 'Native Engine executable and GPU runtime claims are outside this review.'
Add-Claim 'OWNER-DISPOSITION' 'DEFER' 'The reviewer does not synthesize owner acceptance.' 'Owner decisions for the baseline and DGA-0.2 remain separate.'

$blockers = @($script:Findings | Where-Object { $_.severity -eq 'BLOCKER' }).Count
$revises = @($script:Claims | Where-Object { $_.disposition -eq 'REVISE' }).Count
$defers = @($script:Claims | Where-Object { $_.disposition -eq 'DEFER' }).Count
$recommendation = 'ACCEPT'
if ($blockers -gt 0 -or $revises -gt 0) { $recommendation = 'REVISE' }
elseif ($defers -gt 0) { $recommendation = 'DEFER' }

$report = [pscustomobject][ordered]@{
    schemaVersion = 'sharnou.dga-0-2r-review/1'
    reviewerImplementation = [pscustomobject][ordered]@{
        id = 'DGA-0.2R-BOOTSTRAP-INDEPENDENT-REVIEWER'
        implementation = 'Separate PowerShell source. Candidate module, tests and entry point are not imported or invoked.'
        sourceSha256 = $reviewerSha
        sourceGitBlobSha1 = $reviewerBlob
        sourceCommitSha = [string]$env:DGA02R_REVIEWER_COMMIT_SHA
        reviewerWorkflowRunId = [long]$env:DGA02R_REVIEWER_WORKFLOW_RUN_ID
        runtime = $PSVersionTable.PSVersion.ToString()
        mode = 'READ_ONLY_NO_CANDIDATE_EXECUTION'
    }
    target = [pscustomobject][ordered]@{
        repository = [string](Get-Prop $manifest 'repository')
        pullRequest = [int](Get-Prop $manifest 'pullRequest')
        headSha = $actualHead
        baseSha = $baseSha
        mergeBaseSha = $mergeBase
        changedFiles = $actualPaths
        sourceBlobResults = @($blobResults.ToArray())
    }
    windowsEvidence = [pscustomobject][ordered]@{
        workflowRunId = [long](Get-Prop $manifest 'workflowRunId')
        artifactId = [long](Get-Prop $manifest 'artifactId')
        artifactZipSha256 = $zipSha
        artifactDigestMatches = $zipMatches
        artifactMembersMatchPinned = $memberInventoryValid
        testSummaryMatchesPinned = $testSummaryValid
        artifactMembers = @($memberHashes.ToArray())
        testPassed = $(if ($hasMembers) { [int](Get-Prop $summary 'passed' 0) } else { 0 })
        testFailed = $(if ($hasMembers) { [int](Get-Prop $summary 'failed' -1) } else { -1 })
        candidateHeadSha = $(if ($hasMembers) { [string](Get-Prop $summary 'candidateHeadSha' '') } else { '' })
        campaignReportValid = $(if ($hasMembers) { [bool](Get-Prop $campaignReport 'valid' $false) } else { $false })
        executionState = $(if ($hasMembers) { [string](Get-Prop $campaignReport 'executionState' 'UNKNOWN') } else { 'UNKNOWN' })
        acceptedMilestoneCount = $acceptedCount
        apiMetadataConsistent = $apiValid
        pullRequestMetadataConsistent = $prApiValid
        pullRequestState = [string](Get-Prop $pullRequestApi 'state' 'UNKNOWN')
        pullRequestDraft = [bool](Get-Prop $pullRequestApi 'draft' $false)
        pullRequestMerged = [bool](Get-Prop $pullRequestApi 'merged' $true)
        pullRequestApiSha256 = Get-Sha256 ([System.IO.File]::ReadAllBytes($pullRequestApiPath))
        workflowRunApiSha256 = Get-Sha256 ([System.IO.File]::ReadAllBytes($runPath))
        workflowArtifactApiSha256 = Get-Sha256 ([System.IO.File]::ReadAllBytes($artifactApiPath))
        independentlyDownloadedByReviewer = $true
    }
    independentChecks = [pscustomobject][ordered]@{
        strictJsonCorpus = $parserCorpus
        schemaSubsetCorpus = $schemaCorpus
        parsedCandidateFiles = @($astResults.ToArray())
        campaignNodeCount = $nodes.Count
        dgaNodeCount = $dgaCount
        workloadAdapterCounts = $adapterCounts
        topologicalOrder = @($order.ToArray())
        gfxManifestGitBlobSha1 = $manifestBlob
        gfxSchemaGitBlobSha1 = $schemaBlob
        evidenceTrust = [pscustomobject][ordered]@{
            valid = $evidenceTrustValid
            implementationChecks = $evidenceImplementationChecks
            testChecks = $evidenceTestChecks
        }
    }
    claims = @($script:Claims.ToArray())
    findings = @($script:Findings.ToArray())
    technicalRecommendation = $recommendation
    ownerDisposition = 'PENDING_NOT_INFERRED'
    executionAuthorization = 'DISABLED'
    limitations = @(
        'Candidate PowerShell code was inspected as AST source data and was never imported or executed.',
        'The exact Windows Actions artifact was fetched by the read-only reviewer workflow and its downloaded ZIP bytes were rehashed.',
        'Raw read-only workflow-run and artifact API metadata were re-fetched and compared to the pinned target.',
        'Official JSON Schema 2020-12 meta-schema execution remains NOT RUN.',
        'Live graphics source retrieval remains NOT RUN.',
        'No owner acceptance, GitHub approval, merge, release or process execution permission is produced.'
    )
}
$reportPath = [System.IO.Path]::GetFullPath($env:DGA02R_REPORT_PATH)
$reportDirectory = [System.IO.Path]::GetDirectoryName($reportPath)
if (-not (Test-Path -LiteralPath $reportDirectory -PathType Container)) { [void][System.IO.Directory]::CreateDirectory($reportDirectory) }
$reportJson = ConvertTo-Json -InputObject $report -Depth 100 -Compress
$reportBytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($reportJson + [string][char]10)
[System.IO.File]::WriteAllBytes($reportPath,$reportBytes)
$reportSha = Get-Sha256 $reportBytes
[System.IO.File]::WriteAllText($reportPath + '.sha256',$reportSha + '  ' + [System.IO.Path]::GetFileName($reportPath) + [string][char]10,(New-Object System.Text.UTF8Encoding($false)))
Write-Host "DGA-0.2R recommendation: $recommendation"
Write-Host "Reviewer blockers=$blockers reviseClaims=$revises deferClaims=$defers"
Write-Host "DGA-0.2R report SHA-256: $reportSha"
if ($recommendation -eq 'REVISE') { exit 2 }
exit 0
) { throw 'Git tree did not return a canonical blob object ID.' }
    $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = 'git'
    $startInfo.WorkingDirectory = $Root
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    foreach ($argument in @('-C',$Root,'cat-file','blob',$objectId)) {
        [void]$startInfo.ArgumentList.Add([string]$argument)
    }
    $process = [System.Diagnostics.Process]::new()
    $process.StartInfo = $startInfo
    $memory = [System.IO.MemoryStream]::new()
    try {
        if (-not $process.Start()) { throw 'Could not start the fixed read-only Git object query.' }
        $process.StandardOutput.BaseStream.CopyTo($memory)
        $errorText = $process.StandardError.ReadToEnd()
        $process.WaitForExit()
        if ($process.ExitCode -ne 0) { throw ('Git cat-file failed: ' + $errorText) }
        $bytes = $memory.ToArray()
    } finally {
        $memory.Dispose()
        $process.Dispose()
    }
    $computedObjectId = Get-GitBlobSha1 -Bytes $bytes
    if ($computedObjectId -cne $objectId) { throw 'Raw Git blob bytes do not reproduce the tree object ID.' }
    return [pscustomobject]@{objectId=$objectId;bytes=$bytes}
}
function Get-WorkingTreeBlobId {
    param([string]$Root,[string]$RelativePath,[string]$FullPath)
    return Invoke-GitReadOnly -Root $Root -Arguments @('hash-object',('--path=' + $RelativePath),$FullPath)
}
function Get-JsonKind {
    param([AllowNull()][object]$Value)
    if ($null -eq $Value) { return 'null' }
    if ($Value -is [string]) { return 'string' }
    if ($Value -is [bool]) { return 'boolean' }
    if (($Value -is [System.Array]) -or ($Value -is [System.Collections.IList])) { return 'array' }
    if ($Value -is [System.Collections.IDictionary]) { return 'object' }
    if (($Value -is [byte]) -or ($Value -is [int16]) -or ($Value -is [int32]) -or ($Value -is [int64]) -or
        ($Value -is [uint16]) -or ($Value -is [uint32]) -or ($Value -is [uint64])) { return 'integer' }
    if (($Value -is [single]) -or ($Value -is [double]) -or ($Value -is [decimal])) {
        if ([double]$Value -eq [Math]::Truncate([double]$Value)) { return 'integer' }
        return 'number'
    }
    return 'unknown'
}
function Add-SchemaError {
    param([System.Collections.ArrayList]$Errors,[string]$Message)
    [void]$Errors.Add($Message)
}
function Resolve-SchemaPointer {
    param([object]$Root,[string]$Reference)
    if ([string]::IsNullOrWhiteSpace($Reference) -or -not $Reference.StartsWith('#/',[System.StringComparison]::Ordinal)) {
        throw 'Only local JSON Pointer references are supported.'
    }
    $current = $Root
    foreach ($segment in ($Reference.Substring(2) -split '/')) {
        $name = $segment.Replace('~1','/').Replace('~0','~')
        if (-not (Has-Prop $current $name)) { throw 'Unresolved local JSON Pointer reference.' }
        $current = Get-Prop $current $name
    }
    return ,$current
}
function Test-SchemaVocabulary {
    param([object]$Node,[string]$Path,[System.Collections.ArrayList]$Errors)
    if ((Get-JsonKind $Node) -ne 'object') {
        Add-SchemaError $Errors ('Schema node must be an object at ' + $Path)
        return
    }
    $supported = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($keyword in @('$schema','$id','title','description','type','additionalProperties','required','properties','$defs','$ref','const','enum','format','minItems','maxItems','items','minLength','maxLength','pattern','minimum','maximum','uniqueItems','allOf','if','then')) {
        [void]$supported.Add($keyword)
    }
    foreach ($name in (Get-Names $Node)) {
        if (-not $supported.Contains($name)) { Add-SchemaError $Errors ('Unsupported schema keyword ' + $name + ' at ' + $Path) }
    }
    foreach ($containerName in @('properties','$defs')) {
        if (Has-Prop $Node $containerName) {
            $container = Get-Prop $Node $containerName
            if ((Get-JsonKind $container) -ne 'object') {
                Add-SchemaError $Errors ('Schema container must be an object at ' + $Path)
            } else {
                foreach ($name in (Get-Names $container)) {
                    Test-SchemaVocabulary (Get-Prop $container $name) ($Path + '/' + $containerName + '/' + $name) $Errors
                }
            }
        }
    }
    foreach ($containerName in @('items','additionalProperties')) {
        if (Has-Prop $Node $containerName) {
            $child = Get-Prop $Node $containerName
            if ((Get-JsonKind $child) -eq 'object') { Test-SchemaVocabulary $child ($Path + '/' + $containerName) $Errors }
        }
    }
    if (Has-Prop $Node 'allOf') {
        $index = 0
        foreach ($child in (Get-Prop $Node 'allOf')) {
            Test-SchemaVocabulary $child ($Path + '/allOf/' + $index) $Errors
            $index++
        }
    }
    foreach ($containerName in @('if','then')) {
        if (Has-Prop $Node $containerName) {
            Test-SchemaVocabulary (Get-Prop $Node $containerName) ($Path + '/' + $containerName) $Errors
        }
    }
}
function Test-SchemaNode {
    param([AllowNull()][object]$Instance,[object]$Schema,[object]$Root,[string]$Path,[System.Collections.ArrayList]$Errors)
    if ((Get-JsonKind $Schema) -ne 'object') {
        Add-SchemaError $Errors ('Invalid schema node at ' + $Path)
        return
    }
    if (Has-Prop $Schema '$ref') {
        try {
            $target = Resolve-SchemaPointer $Root ([string](Get-Prop $Schema '$ref'))
            Test-SchemaNode $Instance $target $Root $Path $Errors
        } catch { Add-SchemaError $Errors $_.Exception.Message }
    }
    if (Has-Prop $Schema 'type') {
        $expectedTypes = @(Get-Prop $Schema 'type')
        $actual = Get-JsonKind $Instance
        $matched = $false
        foreach ($expected in $expectedTypes) {
            if ([string]$expected -eq 'number' -and ($actual -eq 'integer' -or $actual -eq 'number')) { $matched = $true }
            elseif ([string]$expected -eq $actual) { $matched = $true }
        }
        if (-not $matched) {
            Add-SchemaError $Errors ('Type mismatch at ' + $Path)
            return
        }
    }
    if (Has-Prop $Schema 'const') {
        if ((Convert-CanonicalJson (Get-Prop $Schema 'const')) -cne (Convert-CanonicalJson $Instance)) {
            Add-SchemaError $Errors ('const mismatch at ' + $Path)
        }
    }
    if (Has-Prop $Schema 'enum') {
        $found = $false
        foreach ($candidate in (Get-Prop $Schema 'enum')) {
            if ((Convert-CanonicalJson $candidate) -ceq (Convert-CanonicalJson $Instance)) { $found = $true; break }
        }
        if (-not $found) { Add-SchemaError $Errors ('enum mismatch at ' + $Path) }
    }
    $kind = Get-JsonKind $Instance
    if ($kind -eq 'string') {
        $value = [string]$Instance
        if ((Has-Prop $Schema 'minLength') -and $value.Length -lt [int](Get-Prop $Schema 'minLength')) { Add-SchemaError $Errors ('minLength at ' + $Path) }
        if ((Has-Prop $Schema 'maxLength') -and $value.Length -gt [int](Get-Prop $Schema 'maxLength')) { Add-SchemaError $Errors ('maxLength at ' + $Path) }
        if (Has-Prop $Schema 'pattern') {
            try {
                $regex = [System.Text.RegularExpressions.Regex]::new([string](Get-Prop $Schema 'pattern'),[System.Text.RegularExpressions.RegexOptions]::CultureInvariant,[TimeSpan]::FromMilliseconds(250))
                if (-not $regex.IsMatch($value)) { Add-SchemaError $Errors ('pattern at ' + $Path) }
            } catch { Add-SchemaError $Errors ('invalid pattern at ' + $Path) }
        }
        if (Has-Prop $Schema 'format') {
            $format = [string](Get-Prop $Schema 'format')
            if ($format -eq 'date') {
                $dateValue = [DateTime]::MinValue
                $valid = [DateTime]::TryParseExact($value,'yyyy-MM-dd',[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::None,[ref]$dateValue)
                if (-not $valid) { Add-SchemaError $Errors ('date format at ' + $Path) }
            } elseif ($format -eq 'uri') {
                $uriValue = $null
                if (-not [Uri]::TryCreate($value,[UriKind]::Absolute,[ref]$uriValue)) { Add-SchemaError $Errors ('uri format at ' + $Path) }
            } else { Add-SchemaError $Errors ('unsupported format ' + $format + ' at ' + $Path) }
        }
    }
    if ($kind -eq 'integer' -or $kind -eq 'number') {
        $number = [double]$Instance
        if ((Has-Prop $Schema 'minimum') -and $number -lt [double](Get-Prop $Schema 'minimum')) { Add-SchemaError $Errors ('minimum at ' + $Path) }
        if ((Has-Prop $Schema 'maximum') -and $number -gt [double](Get-Prop $Schema 'maximum')) { Add-SchemaError $Errors ('maximum at ' + $Path) }
    }
    if ($kind -eq 'array') {
        $count = $Instance.Count
        if ((Has-Prop $Schema 'minItems') -and $count -lt [int](Get-Prop $Schema 'minItems')) { Add-SchemaError $Errors ('minItems at ' + $Path) }
        if ((Has-Prop $Schema 'maxItems') -and $count -gt [int](Get-Prop $Schema 'maxItems')) { Add-SchemaError $Errors ('maxItems at ' + $Path) }
        if ((Get-Prop $Schema 'uniqueItems' $false) -eq $true) {
            $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
            foreach ($item in $Instance) {
                $key = Convert-CanonicalJson $item
                if (-not $seen.Add($key)) { Add-SchemaError $Errors ('uniqueItems at ' + $Path) }
            }
        }
        if (Has-Prop $Schema 'items') {
            for ($i = 0; $i -lt $count; $i++) {
                Test-SchemaNode $Instance[$i] (Get-Prop $Schema 'items') $Root ($Path + '[' + $i + ']') $Errors
            }
        }
    }
    if ($kind -eq 'object') {
        if (Has-Prop $Schema 'required') {
            foreach ($name in (Get-Prop $Schema 'required')) {
                if (-not (Has-Prop $Instance ([string]$name))) { Add-SchemaError $Errors ('required at ' + $Path) }
            }
        }
        $properties = Get-Prop $Schema 'properties'
        $known = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        foreach ($name in (Get-Names $properties)) {
            [void]$known.Add($name)
            if (Has-Prop $Instance $name) {
                Test-SchemaNode (Get-Prop $Instance $name) (Get-Prop $properties $name) $Root ($Path + '/' + $name) $Errors
            }
        }
        if (Has-Prop $Schema 'additionalProperties') {
            $additional = Get-Prop $Schema 'additionalProperties'
            foreach ($name in (Get-Names $Instance)) {
                if (-not $known.Contains($name)) {
                    if ($additional -is [bool]) {
                        if (-not $additional) { Add-SchemaError $Errors ('additionalProperties at ' + $Path) }
                    } else {
                        Test-SchemaNode (Get-Prop $Instance $name) $additional $Root ($Path + '/' + $name) $Errors
                    }
                }
            }
        }
    }
    if (Has-Prop $Schema 'allOf') {
        foreach ($subSchema in (Get-Prop $Schema 'allOf')) { Test-SchemaNode $Instance $subSchema $Root $Path $Errors }
    }
    if (Has-Prop $Schema 'if') {
        $probe = New-Object System.Collections.ArrayList
        Test-SchemaNode $Instance (Get-Prop $Schema 'if') $Root $Path $probe
        if ($probe.Count -eq 0 -and (Has-Prop $Schema 'then')) {
            Test-SchemaNode $Instance (Get-Prop $Schema 'then') $Root $Path $Errors
        }
    }
}
function Test-IndependentSchema {
    param([AllowNull()][object]$Instance,[object]$Schema)
    $errors = New-Object System.Collections.ArrayList
    Test-SchemaVocabulary $Schema '$' $errors
    if ($errors.Count -eq 0) { Test-SchemaNode $Instance $Schema $Schema '$' $errors }
    return [pscustomobject]@{ valid=($errors.Count -eq 0); errors=@($errors.ToArray()) }
}
function Test-SchemaCorpus {
    $cases = New-Object System.Collections.ArrayList
    [void]$cases.Add([pscustomobject]@{name='ref pass';instance='3';schema='{"$defs":{"v":{"type":"integer","minimum":1}},"$ref":"#/$defs/v"}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='ref fail';instance='0';schema='{"$defs":{"v":{"type":"integer","minimum":1}},"$ref":"#/$defs/v"}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='unresolved ref';instance='1';schema='{"$ref":"#/$defs/missing"}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='unsupported keyword';instance='{"a":1}';schema='{"type":"object","unevaluatedProperties":false}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='integer pass';instance='2';schema='{"type":"integer"}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='integer fail';instance='"2"';schema='{"type":"integer"}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='number accepts integer';instance='2';schema='{"type":"number"}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='const pass';instance='"red"';schema='{"const":"red"}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='const fail';instance='"blue"';schema='{"const":"red"}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='enum pass';instance='"b"';schema='{"enum":["a","b"]}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='enum fail';instance='"c"';schema='{"enum":["a","b"]}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='required pass';instance='{"id":"x"}';schema='{"type":"object","required":["id"]}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='required fail';instance='{"name":"x"}';schema='{"type":"object","required":["id"]}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='additional false pass';instance='{"id":"x"}';schema='{"type":"object","properties":{"id":{"type":"string"}},"additionalProperties":false}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='additional false fail';instance='{"id":"x","extra":1}';schema='{"type":"object","properties":{"id":{"type":"string"}},"additionalProperties":false}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='additional schema pass';instance='{"extra":3}';schema='{"type":"object","additionalProperties":{"type":"integer"}}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='additional schema fail';instance='{"extra":"3"}';schema='{"type":"object","additionalProperties":{"type":"integer"}}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='allOf pass';instance='5';schema='{"allOf":[{"type":"integer"},{"minimum":1},{"maximum":8}]}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='allOf fail';instance='9';schema='{"allOf":[{"type":"integer"},{"minimum":1},{"maximum":8}]}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='if then pass';instance='{"kind":"A","value":3}';schema='{"if":{"properties":{"kind":{"const":"A"}}},"then":{"required":["value"]}}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='if then fail';instance='{"kind":"A"}';schema='{"if":{"properties":{"kind":{"const":"A"}}},"then":{"required":["value"]}}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='if nonmatching';instance='{"kind":"B"}';schema='{"if":{"properties":{"kind":{"const":"A"}}},"then":{"required":["value"]}}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='string bounds pass';instance='"abc"';schema='{"type":"string","minLength":2,"maxLength":4}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='string bounds fail';instance='"a"';schema='{"type":"string","minLength":2}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='pattern pass';instance='"AB12"';schema='{"type":"string","pattern":"^[A-Z]{2}[0-9]{2}$"}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='pattern fail';instance='"ab12"';schema='{"type":"string","pattern":"^[A-Z]{2}[0-9]{2}$"}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='date pass';instance='"2026-12-12"';schema='{"type":"string","format":"date"}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='date fail';instance='"2026-02-30"';schema='{"type":"string","format":"date"}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='uri pass';instance='"https://sharnou.dev/"';schema='{"type":"string","format":"uri"}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='uri fail';instance='"/local/path"';schema='{"type":"string","format":"uri"}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='format fail closed';instance='"x"';schema='{"type":"string","format":"email"}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='minimum pass';instance='2';schema='{"type":"number","minimum":1,"maximum":3}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='maximum fail';instance='4';schema='{"type":"number","maximum":3}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='array bounds pass';instance='[1,2]';schema='{"type":"array","minItems":1,"maxItems":2}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='array bounds fail';instance='[]';schema='{"type":"array","minItems":1}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='unique pass';instance='[1,2]';schema='{"type":"array","uniqueItems":true}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='unique fail';instance='[1,1]';schema='{"type":"array","uniqueItems":true}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='items pass';instance='[1,2]';schema='{"type":"array","items":{"type":"integer"}}';valid=$true})
    [void]$cases.Add([pscustomobject]@{name='items fail';instance='[1,"2"]';schema='{"type":"array","items":{"type":"integer"}}';valid=$false})
    [void]$cases.Add([pscustomobject]@{name='case keyword fail';instance='"x"';schema='{"TYPE":"string"}';valid=$false})
    $passed = 0
    $failures = New-Object System.Collections.ArrayList
    foreach ($case in $cases) {
        try {
            $instanceValue = Read-StrictJsonBytes -Bytes ([System.Text.Encoding]::UTF8.GetBytes($case.instance))
            $schemaValue = Read-StrictJsonBytes -Bytes ([System.Text.Encoding]::UTF8.GetBytes($case.schema))
            $result = Test-IndependentSchema $instanceValue $schemaValue
            if ([bool]$result.valid -eq [bool]$case.valid) { $passed++ } else { [void]$failures.Add($case.name) }
        } catch {
            [void]$failures.Add($case.name)
        }
    }
    return [pscustomobject]@{passed=$passed;failed=@($failures.ToArray());total=$cases.Count}
}

function Test-StrictReaderCorpus {
    $tests = @(
        [pscustomobject]@{name='duplicate exact';json=[string]::new([char[]](123,34,107,34,58,49,44,34,107,34,58,50,125));reject=$true},
        [pscustomobject]@{name='duplicate escaped';json=[string]::new([char[]](123,34,107,101,121,34,58,49,44,34,92,117,48,48,54,98,101,121,34,58,50,125));reject=$true},
        [pscustomobject]@{name='comment';json=[string]::new([char[]](123,34,118,34,58,49,47,42,120,42,47,125));reject=$true},
        [pscustomobject]@{name='trailing comma';json=[string]::new([char[]](123,34,118,34,58,49,44,125));reject=$true},
        [pscustomobject]@{name='case distinct';json=[string]::new([char[]](123,34,65,34,58,49,44,34,97,34,58,50,125));reject=$false},
        [pscustomobject]@{name='empty array';json='[]';reject=$false},
        [pscustomobject]@{name='single array';json='[1]';reject=$false},
        [pscustomobject]@{name='many array';json='[1,2,3]';reject=$false}
    )
    $passed = 0
    $failed = New-Object System.Collections.ArrayList
    foreach ($test in $tests) {
        $rejected = $false
        $value = $null
        try { $value = Read-StrictJsonBytes -Bytes ([System.Text.Encoding]::UTF8.GetBytes($test.json)) }
        catch { $rejected = $true }
        if ($rejected -eq $test.reject) { $passed++ } else { [void]$failed.Add($test.name) }
    }
    foreach ($bytes in @([byte[]](195,40),[byte[]](239,187,191,123,125))) {
        $rejected = $false
        try { $null = Read-StrictJsonBytes -Bytes $bytes } catch { $rejected = $true }
        if ($rejected) { $passed++ } else { [void]$failed.Add('invalid UTF-8 or BOM') }
    }
    return [pscustomobject]@{passed=$passed;failed=@($failed.ToArray());total=($tests.Count+2)}
}

$inputRoot = [System.IO.Path]::GetFullPath($env:DGA02R_INPUT_ROOT)
$candidateRoot = [System.IO.Path]::GetFullPath($env:DGA02R_CANDIDATE_ROOT)
$gfxRoot = [System.IO.Path]::GetFullPath($env:DGA02R_GFX_ROOT)
$manifest = Read-StrictJsonFile -Path (Join-Path $inputRoot 'review-inputs.json') -MaximumBytes 1048576
$reviewerPath = $MyInvocation.MyCommand.Path
$reviewerBytes = [System.IO.File]::ReadAllBytes($reviewerPath)
$reviewerSha = Get-Sha256 $reviewerBytes
$reviewerBlob = Get-GitBlobSha1 $reviewerBytes

$targetSha = [string](Get-Prop $manifest 'targetHeadSha' '')
$baseSha = [string](Get-Prop $manifest 'baseSha' '')
$actualHead = Invoke-GitReadOnly -Root $candidateRoot -Arguments @('rev-parse','HEAD')
$mergeBase = Invoke-GitReadOnly -Root $candidateRoot -Arguments @('merge-base',$baseSha,$targetSha)
$changedRaw = Invoke-GitReadOnly -Root $candidateRoot -Arguments @('diff','--name-only',($baseSha + '...' + $targetSha))
$actualPaths = @($changedRaw -split [string][char]10 | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
$expectedPaths = @((Get-Prop $manifest 'expectedChangedFiles' @()))
[Array]::Sort($actualPaths,[System.StringComparer]::Ordinal)
[Array]::Sort($expectedPaths,[System.StringComparer]::Ordinal)
$pathsValid = ([string]::Join([string][char]10,[string[]]$actualPaths) -ceq [string]::Join([string][char]10,[string[]]$expectedPaths))
$sourceValid = ($actualHead -ceq $targetSha) -and ($mergeBase -ceq $baseSha) -and $pathsValid
$blobResults = New-Object System.Collections.ArrayList
$sourceBlobs = @(Get-Prop $manifest 'sourceBlobs' @())
foreach ($record in $sourceBlobs) {
    $relative = [string](Get-Prop $record 'path' '')
    $expectedBlob = [string](Get-Prop $record 'gitBlobSha1' '')
    $fullPath = Join-Path $candidateRoot ($relative.Replace('/',[System.IO.Path]::DirectorySeparatorChar))
    if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
        $sourceValid = $false
        Add-Finding 'SRC-MISSING' 'BLOCKER' 'A pinned candidate source file is missing.'
        continue
    }
    $bytes = [System.IO.File]::ReadAllBytes($fullPath)
    $blobSha = Get-GitBlobSha1 $bytes
    $sha256 = Get-Sha256 $bytes
    $matches = ($blobSha -ceq $expectedBlob)
    if (-not $matches) {
        $sourceValid = $false
        Add-Finding 'SRC-BLOB' 'BLOCKER' 'A candidate file Git blob does not match the immutable input manifest.'
    }
    [void]$blobResults.Add([pscustomobject]@{path=$relative;gitBlobSha1=$blobSha;sha256=$sha256;byteLength=$bytes.Length;matches=$matches})
}
$sourceDisposition = 'REVISE'
if ($sourceValid -and $blobResults.Count -eq $sourceBlobs.Count) { $sourceDisposition = 'ACCEPT' }
Add-Claim 'SRC-IDENTITY' $sourceDisposition 'Target head and all changed file Git blob identities were recomputed from immutable checked-out bytes.' ''

$scriptPaths = @('Tools/DevAgent/EcosystemCampaign.psm1','Tools/DevAgent/Invoke-EcosystemCampaign.ps1','Tests/Test-EcosystemCampaign.ps1')
$forbidden = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($name in @('Start-Process','Invoke-Expression','Invoke-WebRequest','Invoke-RestMethod','Start-Job','Start-ThreadJob','Start-BitsTransfer','Add-Type')) { [void]$forbidden.Add($name) }
$syntaxValid = $true
$boundaryValid = $true
$moduleText = ''
$testText = ''
$astResults = New-Object System.Collections.ArrayList
foreach ($relative in $scriptPaths) {
    $fullPath = Join-Path $candidateRoot ($relative.Replace('/',[System.IO.Path]::DirectorySeparatorChar))
    $text = [System.IO.File]::ReadAllText($fullPath,[System.Text.UTF8Encoding]::new($false,$true))
    if ($relative -ceq 'Tools/DevAgent/EcosystemCampaign.psm1') { $moduleText = $text }
    if ($relative -ceq 'Tests/Test-EcosystemCampaign.ps1') { $testText = $text }
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($fullPath,[ref]$tokens,[ref]$errors)
    $parseCount = @($errors).Count
    if ($parseCount -gt 0) { $syntaxValid = $false; Add-Finding 'PS-SYNTAX' 'BLOCKER' 'A candidate PowerShell file contains syntax errors.' }
    $commands = $ast.FindAll({param($node) $node -is [System.Management.Automation.Language.CommandAst]},$true)
    foreach ($command in $commands) {
        $name = $command.GetCommandName()
        if ($null -ne $name -and $forbidden.Contains($name)) {
            $boundaryValid = $false
            Add-Finding 'SEC-COMMAND' 'BLOCKER' 'A restricted process, network or dynamic execution command was found.'
        }
    }
    $types = $ast.FindAll({param($node) $node -is [System.Management.Automation.Language.TypeExpressionAst]},$true)
    foreach ($type in $types) {
        if ([string]$type.TypeName.FullName -match '(System\.Diagnostics\.Process|System\.Net\.|System\.Runtime\.InteropServices\.Marshal)') {
            $boundaryValid = $false
            Add-Finding 'SEC-TYPE' 'BLOCKER' 'A restricted process or network type reference was found.'
        }
    }
    [void]$astResults.Add([pscustomobject]@{path=$relative;parseErrors=$parseCount;commands=$commands.Count})
}
$syntaxDisposition = 'REVISE'
if ($syntaxValid) { $syntaxDisposition = 'ACCEPT' }
Add-Claim 'PS-SYNTAX' $syntaxDisposition 'Candidate PowerShell files were parsed as AST data and were not imported or executed.' ''
$boundaryDisposition = 'REVISE'
if ($boundaryValid) { $boundaryDisposition = 'ACCEPT' }
Add-Claim 'EXECUTION-BOUNDARY' $boundaryDisposition 'Candidate command and type ASTs were scanned for process, shell, network and native entry points.' 'Static analysis cannot prove absence of all obfuscated behavior.'

$strictSource = $moduleText.Contains('System.Text.Json.JsonDocument') -and
    $moduleText.Contains('JsonCommentHandling]::Disallow') -and
    $moduleText.Contains('AllowTrailingCommas = $false')
$strictTests = $testText.Contains('reject exact duplicate JSON property names') -and
    $testText.Contains('Unicode escape') -and
    $testText.Contains('case-distinct JSON member names') -and
    $testText.Contains('reject non-standard JSON comments') -and
    $testText.Contains('reject non-standard JSON trailing commas')
$parserCorpus = Test-StrictReaderCorpus
$parserValid = ($parserCorpus.failed.Count -eq 0 -and $parserCorpus.passed -eq $parserCorpus.total)
$parserDisposition = 'REVISE'
if ($strictSource -and $strictTests -and $parserValid) { $parserDisposition = 'ACCEPT' }
Add-Claim 'STRICT-JSON' $parserDisposition ('Independent strict JSON corpus passed ' + $parserCorpus.passed + ' of ' + $parserCorpus.total + ' cases.') 'Candidate parser code is not imported or executed by reviewer.'

$schemaCorpus = Test-SchemaCorpus
$schemaValid = ($schemaCorpus.failed.Count -eq 0 -and $schemaCorpus.passed -eq $schemaCorpus.total)
$schemaDisposition = 'REVISE'
if ($schemaValid) { $schemaDisposition = 'ACCEPT' }
Add-Claim 'SCHEMA-SUBSET' $schemaDisposition ('Independent schema semantic corpus passed ' + $schemaCorpus.passed + ' of ' + $schemaCorpus.total + ' cases.') 'This does not represent official JSON Schema 2020-12 meta-schema execution or complete standards conformance.'

$campaign = Read-StrictJsonFile -Path (Join-Path $candidateRoot 'Projects/DevAgent/EcosystemCampaign.v1.json')
$nodes = New-Object System.Collections.ArrayList
foreach ($node in (Get-Prop $campaign 'milestones' @())) {
    [void]$nodes.Add([pscustomobject]@{id=[string](Get-Prop $node 'id');dependencies=@(Get-Prop $node 'dependsOn' @());scope='DGA'})
}
$adapterCounts = [System.Collections.Generic.Dictionary[string,int]]::new([System.StringComparer]::Ordinal)
foreach ($adapter in (Get-Prop $campaign 'workloadAdapters' @())) {
    $adapterId = [string](Get-Prop $adapter 'adapterId')
    $snapshot = Get-Prop $adapter 'sourceManifestSnapshot'
    if ($adapterId -ceq 'gfx-campaign-v1' -and $null -ne $snapshot) { $workloadNodes = @(Get-Prop $snapshot 'milestones' @()) }
    else { $workloadNodes = @(Get-Prop $adapter 'milestones' @()) }
    $adapterCounts[$adapterId] = $workloadNodes.Count
    foreach ($node in $workloadNodes) {
        [void]$nodes.Add([pscustomobject]@{id=[string](Get-Prop $node 'id');dependencies=@(Get-Prop $node 'dependsOn' @());scope=$adapterId})
    }
}
$index = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
$indegree = [System.Collections.Generic.Dictionary[string,int]]::new([System.StringComparer]::Ordinal)
$outgoing = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
$dagValid = $true
foreach ($node in $nodes) {
    if ([string]::IsNullOrWhiteSpace($node.id) -or $index.ContainsKey($node.id)) {
        $dagValid = $false
        Add-Finding 'DAG-ID' 'BLOCKER' 'Empty or duplicate ordinal milestone ID.'
        continue
    }
    $index.Add($node.id,$node)
    $indegree.Add($node.id,0)
    $outgoing.Add($node.id,(New-Object System.Collections.ArrayList))
}
foreach ($node in $nodes) {
    if (-not $index.ContainsKey($node.id)) { continue }
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($dependency in $node.dependencies) {
        if (-not $seen.Add([string]$dependency) -or [string]$dependency -ceq $node.id -or -not $index.ContainsKey([string]$dependency)) {
            $dagValid = $false
            Add-Finding 'DAG-EDGE' 'BLOCKER' 'Duplicate, self or dangling dependency edge.'
            continue
        }
        $indegree[$node.id] = $indegree[$node.id] + 1
        [void]$outgoing[[string]$dependency].Add($node.id)
    }
}
$ready = New-Object System.Collections.ArrayList
foreach ($id in $indegree.Keys) { if ($indegree[$id] -eq 0) { [void]$ready.Add($id) } }
$order = New-Object System.Collections.ArrayList
while ($ready.Count -gt 0) {
    $readyItems = [string[]]@($ready.ToArray())
    [Array]::Sort($readyItems,[System.StringComparer]::Ordinal)
    $id = $readyItems[0]
    [void]$ready.Remove($id)
    [void]$order.Add($id)
    foreach ($child in $outgoing[$id]) {
        $indegree[$child] = $indegree[$child] - 1
        if ($indegree[$child] -eq 0) { [void]$ready.Add($child) }
    }
}
if ($order.Count -ne $nodes.Count) { $dagValid = $false; Add-Finding 'DAG-CYCLE' 'BLOCKER' 'Dependency cycle found.' }
$dgaCount = @($nodes | Where-Object { $_.scope -ceq 'DGA' }).Count
$countsValid = ($nodes.Count -eq 34 -and $dgaCount -eq 11 -and
    $adapterCounts['gfx-campaign-v1'] -eq 11 -and
    $adapterCounts['pixel-art-engine-v1'] -eq 6 -and
    $adapterCounts['hybrid-25d-engine-v1'] -eq 6)
if (-not $countsValid) { $dagValid = $false; Add-Finding 'DAG-COUNT' 'BLOCKER' 'The retained combined graph counts do not match.' }
$dagDisposition = 'REVISE'
if ($dagValid) { $dagDisposition = 'ACCEPT' }
Add-Claim 'DAG-PLAN' $dagDisposition 'The complete multi-workload DAG was reconstructed with ordinal identity and independently topologically sorted.' ''

$gfxAdapter = @((Get-Prop $campaign 'workloadAdapters' @()) | Where-Object { (Get-Prop $_ 'adapterId') -ceq 'gfx-campaign-v1' }) | Select-Object -First 1
$gfxManifestBytes = [System.IO.File]::ReadAllBytes((Join-Path $gfxRoot 'Projects/DevAgent/GfxCampaign.v1.json'))
$gfxSchemaBytes = [System.IO.File]::ReadAllBytes((Join-Path $gfxRoot 'Schemas/DevAgent/GfxCampaign.v1.schema.json'))
$gfxManifest = Read-StrictJsonBytes -Bytes $gfxManifestBytes
$gfxSchema = Read-StrictJsonBytes -Bytes $gfxSchemaBytes
$manifestBlob = Get-GitBlobSha1 $gfxManifestBytes
$schemaBlob = Get-GitBlobSha1 $gfxSchemaBytes
$gfxValid = ((Convert-CanonicalJson $gfxManifest) -ceq (Convert-CanonicalJson (Get-Prop $gfxAdapter 'sourceManifestSnapshot'))) -and
    ((Convert-CanonicalJson $gfxSchema) -ceq (Convert-CanonicalJson (Get-Prop $gfxAdapter 'sourceSchemaSnapshot'))) -and
    ($manifestBlob -ceq [string](Get-Prop $gfxAdapter 'sourceGitBlobSha')) -and
    ($schemaBlob -ceq [string](Get-Prop $gfxAdapter 'sourceSchemaGitBlobSha'))
$gfxDisposition = 'REVISE'
if ($gfxValid) { $gfxDisposition = 'ACCEPT' }
Add-Claim 'GFX-ADAPTER' $gfxDisposition 'Pinned graphics manifest and schema bytes were rehashed and compared against embedded adapter snapshots.' 'Live graphics source refetch was not run.'

$zipPath = Join-Path $inputRoot ([string](Get-Prop $manifest 'artifactZipName'))
$zipBytes = [System.IO.File]::ReadAllBytes($zipPath)
$zipSha = Get-Sha256 $zipBytes
$zipMatches = ($zipSha -ceq [string](Get-Prop $manifest 'artifactSha256'))
if (-not $zipMatches) { Add-Finding 'ZIP-HASH' 'BLOCKER' 'Actual artifact ZIP SHA-256 differs from pinned expected hash.' }
$memory = [System.IO.MemoryStream]::new($zipBytes)
$archive = [System.IO.Compression.ZipArchive]::new($memory,[System.IO.Compression.ZipArchiveMode]::Read,$false)
$memberHashes = New-Object System.Collections.ArrayList
$documents = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
try {
    foreach ($entry in $archive.Entries) {
        $part = New-Object System.IO.MemoryStream
        $stream = $entry.Open()
        try { $stream.CopyTo($part) } finally { $stream.Dispose() }
        $bytes = $part.ToArray()
        $part.Dispose()
        [void]$memberHashes.Add([pscustomobject]@{name=$entry.FullName;length=$bytes.Length;sha256=(Get-Sha256 $bytes)})
        if ($entry.FullName.EndsWith('.json',[System.StringComparison]::OrdinalIgnoreCase)) {
            $documents.Add($entry.FullName,(Read-StrictJsonBytes -Bytes $bytes))
        }
    }
} finally { $archive.Dispose(); $memory.Dispose() }
$summaryName = 'DGA-0.2-TestSummary.json'
$bundleName = 'DGA-0.2-TestEvidenceBundle.json'
$reportName = 'DGA-0.2-CampaignReport.json'
$hasMembers = $documents.ContainsKey($summaryName) -and $documents.ContainsKey($bundleName) -and $documents.ContainsKey($reportName)
$summary = $null
$campaignReport = $null
$acceptedCount = -1
$artifactValid = $false
if ($hasMembers) {
    $summary = $documents[$summaryName]
    $campaignReport = $documents[$reportName]
    $passed = [int](Get-Prop $summary 'passed' 0)
    $failed = [int](Get-Prop $summary 'failed' -1)
    $total = [int](Get-Prop $summary 'total' 0)
    $candidateHead = [string](Get-Prop $summary 'candidateHeadSha' '')
    $plan = Get-Prop $campaignReport 'plan'
    $acceptedCount = @((Get-Prop $plan 'acceptedMilestones' @())).Count
    $artifactValid = $zipMatches -and $passed -gt 0 -and $failed -eq 0 -and $total -eq $passed -and
        ((Get-Prop $summary 'result') -ceq 'PASS') -and ($candidateHead -ceq $targetSha) -and
        ((Get-Prop $campaignReport 'valid') -eq $true) -and
        ((Get-Prop $campaignReport 'executionState') -ceq 'DISABLED') -and ($acceptedCount -eq 0)
}
if (-not $artifactValid) { Add-Finding 'ZIP-CONTENT' 'BLOCKER' 'Artifact test summary/report failed exact-head integrity checks.' }

$runRecord = Read-StrictJsonFile -Path (Join-Path $inputRoot 'workflow-run.json') -MaximumBytes 1048576
$artifactResponse = Read-StrictJsonFile -Path (Join-Path $inputRoot 'workflow-artifact.json') -MaximumBytes 1048576
$artifactRows = @((Get-Prop $artifactResponse 'artifacts' @()))
$runPullRequests = @((Get-Prop $runRecord 'pull_requests' @()))
$artifactRecord = if ($artifactRows.Count -eq 1) { $artifactRows[0] } else { $null }
$pullRequestRecord = if ($runPullRequests.Count -eq 1) { $runPullRequests[0] } else { $null }
$runHead = [string](Get-Prop $runRecord 'head_sha' '')
$prHead = [string](Get-Prop (Get-Prop $pullRequestRecord 'head') 'sha' '')
$prBase = [string](Get-Prop (Get-Prop $pullRequestRecord 'base') 'sha' '')
$artifactWorkflow = Get-Prop $artifactRecord 'workflow_run'
$apiValid = ($runHead -ceq $targetSha) -and ($prHead -ceq $targetSha) -and ($prBase -ceq $baseSha) -and
    ((Get-Prop $runRecord 'status') -ceq 'completed') -and
    ((Get-Prop $runRecord 'conclusion') -ceq 'success') -and
    ([long](Get-Prop $runRecord 'id' 0) -eq [long](Get-Prop $manifest 'workflowRunId' 0)) -and
    ([long](Get-Prop $artifactRecord 'id' 0) -eq [long](Get-Prop $manifest 'artifactId' 0)) -and
    ((Get-Prop $artifactRecord 'digest') -ceq ('sha256:' + $zipSha)) -and
    ([long](Get-Prop $artifactWorkflow 'id' 0) -eq [long](Get-Prop $manifest 'workflowRunId' 0)) -and
    ((Get-Prop $artifactWorkflow 'head_sha') -ceq $targetSha)
if (-not $apiValid) { Add-Finding 'API-BINDING' 'BLOCKER' 'Read-only Actions run or artifact API data is not bound to the exact target.' }
$artifactDisposition = 'REVISE'
if ($artifactValid -and $apiValid) { $artifactDisposition = 'ACCEPT' }
Add-Claim 'WINDOWS-CI-ARTIFACT' $artifactDisposition 'Actual workflow artifact ZIP bytes and directly fetched read-only Actions run and artifact metadata were independently checked.' ''

Add-Claim 'JSON-SCHEMA-2020-12-META' 'DEFER' 'The declared supported keyword subset was independently exercised.' 'Official JSON Schema 2020-12 meta-schema execution was not run.'
Add-Claim 'LIVE-GFX-RETRIEVAL' 'DEFER' 'Pinned graphics source files were compared to adapter snapshots.' 'Live HTTP graphics source refetch was not run.'
Add-Claim 'PRODUCT-RUNTIME-GPU' 'EXCLUDE' 'DGA-0.2 scope is campaign validation and evidence planning only.' 'Native Engine executable and GPU runtime claims are outside this review.'
Add-Claim 'OWNER-DISPOSITION' 'DEFER' 'The reviewer does not synthesize owner acceptance.' 'Owner decisions for the baseline and DGA-0.2 remain separate.'

$blockers = @($script:Findings | Where-Object { $_.severity -eq 'BLOCKER' }).Count
$revises = @($script:Claims | Where-Object { $_.disposition -eq 'REVISE' }).Count
$defers = @($script:Claims | Where-Object { $_.disposition -eq 'DEFER' }).Count
$recommendation = 'ACCEPT'
if ($blockers -gt 0 -or $revises -gt 0) { $recommendation = 'REVISE' }
elseif ($defers -gt 0) { $recommendation = 'DEFER' }

$report = [pscustomobject][ordered]@{
    schemaVersion = 'sharnou.dga-0-2r-review/1'
    reviewerImplementation = [pscustomobject][ordered]@{
        id = 'DGA-0.2R-BOOTSTRAP-INDEPENDENT-REVIEWER'
        implementation = 'Separate PowerShell source. Candidate module, tests and entry point are not imported or invoked.'
        sourceSha256 = $reviewerSha
        sourceGitBlobSha1 = $reviewerBlob
        sourceCommitSha = [string]$env:DGA02R_REVIEWER_COMMIT_SHA
        reviewerWorkflowRunId = [long]$env:DGA02R_REVIEWER_WORKFLOW_RUN_ID
        runtime = $PSVersionTable.PSVersion.ToString()
        mode = 'READ_ONLY_NO_CANDIDATE_EXECUTION'
    }
    target = [pscustomobject][ordered]@{
        repository = [string](Get-Prop $manifest 'repository')
        pullRequest = [int](Get-Prop $manifest 'pullRequest')
        headSha = $actualHead
        baseSha = $baseSha
        mergeBaseSha = $mergeBase
        changedFiles = $actualPaths
        sourceBlobResults = @($blobResults.ToArray())
    }
    windowsEvidence = [pscustomobject][ordered]@{
        workflowRunId = [long](Get-Prop $manifest 'workflowRunId')
        artifactId = [long](Get-Prop $manifest 'artifactId')
        artifactZipSha256 = $zipSha
        artifactDigestMatches = $zipMatches
        artifactMembers = @($memberHashes.ToArray())
        testPassed = $(if ($hasMembers) { [int](Get-Prop $summary 'passed' 0) } else { 0 })
        testFailed = $(if ($hasMembers) { [int](Get-Prop $summary 'failed' -1) } else { -1 })
        candidateHeadSha = $(if ($hasMembers) { [string](Get-Prop $summary 'candidateHeadSha' '') } else { '' })
        campaignReportValid = $(if ($hasMembers) { [bool](Get-Prop $campaignReport 'valid' $false) } else { $false })
        executionState = $(if ($hasMembers) { [string](Get-Prop $campaignReport 'executionState' 'UNKNOWN') } else { 'UNKNOWN' })
        acceptedMilestoneCount = $acceptedCount
        apiMetadataConsistent = $apiValid
        independentlyDownloadedByReviewer = $true
    }
    independentChecks = [pscustomobject][ordered]@{
        strictJsonCorpus = $parserCorpus
        schemaSubsetCorpus = $schemaCorpus
        parsedCandidateFiles = @($astResults.ToArray())
        campaignNodeCount = $nodes.Count
        dgaNodeCount = $dgaCount
        workloadAdapterCounts = $adapterCounts
        topologicalOrder = @($order.ToArray())
        gfxManifestGitBlobSha1 = $manifestBlob
        gfxSchemaGitBlobSha1 = $schemaBlob
    }
    claims = @($script:Claims.ToArray())
    findings = @($script:Findings.ToArray())
    technicalRecommendation = $recommendation
    ownerDisposition = 'PENDING_NOT_INFERRED'
    executionAuthorization = 'DISABLED'
    limitations = @(
        'Candidate PowerShell code was inspected as AST source data and was never imported or executed.',
        'The exact Windows Actions artifact was fetched by the read-only reviewer workflow and its downloaded ZIP bytes were rehashed.',
        'Raw read-only workflow-run and artifact API metadata were re-fetched and compared to the pinned target.',
        'Official JSON Schema 2020-12 meta-schema execution remains NOT RUN.',
        'Live graphics source retrieval remains NOT RUN.',
        'No owner acceptance, GitHub approval, merge, release or process execution permission is produced.'
    )
}
$reportPath = [System.IO.Path]::GetFullPath($env:DGA02R_REPORT_PATH)
$reportDirectory = [System.IO.Path]::GetDirectoryName($reportPath)
if (-not (Test-Path -LiteralPath $reportDirectory -PathType Container)) { [void][System.IO.Directory]::CreateDirectory($reportDirectory) }
$reportJson = ConvertTo-Json -InputObject $report -Depth 100 -Compress
$reportBytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($reportJson + [string][char]10)
[System.IO.File]::WriteAllBytes($reportPath,$reportBytes)
$reportSha = Get-Sha256 $reportBytes
[System.IO.File]::WriteAllText($reportPath + '.sha256',$reportSha + '  ' + [System.IO.Path]::GetFileName($reportPath) + [string][char]10,(New-Object System.Text.UTF8Encoding($false)))
Write-Host "DGA-0.2R recommendation: $recommendation"
Write-Host "Reviewer blockers=$blockers reviseClaims=$revises deferClaims=$defers"
Write-Host "DGA-0.2R report SHA-256: $reportSha"
if ($recommendation -eq 'REVISE') { exit 2 }
exit 0
