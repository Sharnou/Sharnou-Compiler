Set-StrictMode -Version 2.0

$script:EcoSupportedSchemaKeywords = @(
    '$schema', '$id', 'title', 'description', 'type', 'additionalProperties',
    'required', 'properties', '$defs', '$ref', 'const', 'enum', 'format',
    'minItems', 'maxItems', 'items', 'minLength', 'maxLength', 'pattern',
    'minimum', 'maximum', 'uniqueItems', 'allOf', 'if', 'then'
)

function Test-EcoHasProperty {
    param([object]$InputObject, [string]$Name)
    if ($null -eq $InputObject) { return $false }
    if ($InputObject -is [System.Collections.IDictionary]) {
        foreach ($key in $InputObject.Keys) { if ([string]$key -ceq $Name) { return $true } }
        return $false
    }
    foreach ($property in $InputObject.PSObject.Properties) {
        if ([string]$property.Name -ceq $Name) { return $true }
    }
    return $false
}
function Get-EcoProperty {
    param([object]$InputObject, [string]$Name, [object]$Default = $null)
    if ($null -eq $InputObject) { return $Default }
    if ($InputObject -is [System.Collections.IDictionary]) {
        foreach ($key in $InputObject.Keys) {
            if ([string]$key -ceq $Name) { return $InputObject[$key] }
        }
        return $Default
    }
    foreach ($property in $InputObject.PSObject.Properties) {
        if ([string]$property.Name -ceq $Name) { return $property.Value }
    }
    return $Default
}
function Get-EcoPropertyNames {
    param([object]$InputObject)
    if ($null -eq $InputObject) { return @() }
    if ($InputObject -is [System.Collections.IDictionary]) {
        return @($InputObject.Keys | ForEach-Object { [string]$_ })
    }
    return @($InputObject.PSObject.Properties | ForEach-Object { [string]$_.Name })
}

function Get-EcoJsonType {
    param([object]$Value)
    if ($null -eq $Value) { return 'null' }
    if ($Value -is [string]) { return 'string' }
    if ($Value -is [bool]) { return 'boolean' }
    if (($Value -is [System.Array]) -or ($Value -is [System.Collections.IList])) { return 'array' }
    if (($Value -is [System.Collections.IDictionary]) -or ($Value -is [System.Management.Automation.PSCustomObject])) { return 'object' }
    if (($Value -is [byte]) -or ($Value -is [int16]) -or ($Value -is [int32]) -or ($Value -is [int64]) -or ($Value -is [uint16]) -or ($Value -is [uint32]) -or ($Value -is [uint64])) { return 'integer' }
    if (($Value -is [single]) -or ($Value -is [double]) -or ($Value -is [decimal])) {
        if ([double]$Value -eq [Math]::Truncate([double]$Value)) { return 'integer' }
        return 'number'
    }
    return 'unknown'
}
function ConvertTo-EcoCanonicalValue {
    param([AllowNull()][object]$Value)
    if ($null -eq $Value) { return $null }
    $kind = Get-EcoJsonType $Value
    if ($kind -eq 'array') {
        $items = New-Object System.Collections.ArrayList
        foreach ($item in $Value) { $null = $items.Add((ConvertTo-EcoCanonicalValue $item)) }
        return ,($items.ToArray())
    }
    if ($kind -eq 'object') {
        $names = [string[]](Get-EcoPropertyNames $Value)
        [Array]::Sort($names, [System.StringComparer]::Ordinal)
        $ordered = [System.Collections.Specialized.OrderedDictionary]::new([System.StringComparer]::Ordinal)
        foreach ($name in $names) {
            $propertyValue = $null
            if ($Value -is [System.Collections.IDictionary]) {
                foreach ($key in $Value.Keys) {
                    if ([string]$key -ceq $name) { $propertyValue = $Value[$key]; break }
                }
            } else {
                # Enumerate properties with ordinal name matching: the PSObject
                # collection indexer can resolve case-only collisions incorrectly.
                # Local assignment preserves empty and singleton array values.
                foreach ($property in $Value.PSObject.Properties) {
                    if ([string]$property.Name -ceq $name) { $propertyValue = $property.Value; break }
                }
            }
            $canonicalPropertyValue = ConvertTo-EcoCanonicalValue -Value $propertyValue
            $ordered.Add($name,$canonicalPropertyValue)
        }
        return $ordered
    }
    return $Value
}

function ConvertTo-EcosystemCanonicalJson {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][AllowNull()][object]$Value)
    $canonical = ConvertTo-EcoCanonicalValue $Value
    $json = ConvertTo-Json -InputObject $canonical -Depth 100 -Compress
    return ($json + [string][char]10)
}
function ConvertFrom-EcoStrictJsonElement {
    param([Parameter(Mandatory=$true)][System.Text.Json.JsonElement]$Element,[string]$Path)
    switch ($Element.ValueKind.ToString()) {
        'Object' {
            $properties = [System.Collections.Specialized.OrderedDictionary]::new([System.StringComparer]::Ordinal)
            foreach ($property in $Element.EnumerateObject()) {
                $name = [string]$property.Name
                if ($properties.Contains($name)) { throw "Duplicate JSON property '$name' at $Path." }
                $escapedName = $name.Replace('~','~0').Replace('/','~1')
                $childPath = "$Path/$escapedName"
                $child = ConvertFrom-EcoStrictJsonElement -Element $property.Value -Path $childPath
                $properties.Add($name,$child)
            }
            return ,$properties
        }
        'Array' {
            $items = New-Object System.Collections.ArrayList
            $index = 0
            foreach ($item in $Element.EnumerateArray()) {
                $child = ConvertFrom-EcoStrictJsonElement -Element $item -Path "$Path[$index]"
                $null = $items.Add($child)
                $index++
            }
            return ,($items.ToArray())
        }
        'String' { return $Element.GetString() }
        'Number' {
            [long]$integerValue = 0
            if ($Element.TryGetInt64([ref]$integerValue)) { return $integerValue }
            [decimal]$decimalValue = 0
            if ($Element.TryGetDecimal([ref]$decimalValue)) { return $decimalValue }
            [double]$numberValue = 0
            if ($Element.TryGetDouble([ref]$numberValue) -and -not [double]::IsNaN($numberValue) -and -not [double]::IsInfinity($numberValue)) { return $numberValue }
            throw "JSON number is outside the supported numeric range at $Path."
        }
        'True' { return $true }
        'False' { return $false }
        'Null' { return $null }
        default { throw "Unsupported JSON token '$($Element.ValueKind)' at $Path." }
    }
}
function ConvertFrom-EcosystemJsonBytes {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][byte[]]$Bytes,[int]$MaximumBytes=1048576,[string]$Label='JSON input')
    if ($Bytes.Length -gt $MaximumBytes) { throw "$Label exceeds the configured byte limit." }
    if ($Bytes.Length -ge 3 -and $Bytes[0] -eq 0xEF -and $Bytes[1] -eq 0xBB -and $Bytes[2] -eq 0xBF) { throw "$Label must be UTF-8 without a BOM." }
    $utf8 = New-Object System.Text.UTF8Encoding($false, $true)
    try { $text = $utf8.GetString($Bytes) } catch { throw "$Label contains malformed UTF-8: $($_.Exception.Message)" }
    $options = [System.Text.Json.JsonDocumentOptions]::new()
    $options.AllowTrailingCommas = $false
    $options.CommentHandling = [System.Text.Json.JsonCommentHandling]::Disallow
    $options.MaxDepth = 256
    $document = $null
    try {
        $document = [System.Text.Json.JsonDocument]::Parse($text,$options)
        return (ConvertFrom-EcoStrictJsonElement -Element $document.RootElement -Path '$')
    } catch {
        throw "$Label is malformed or non-strict JSON: $($_.Exception.Message)"
    } finally {
        if ($null -ne $document) { $document.Dispose() }
    }
}
function Resolve-EcoJsonPointer {
    param([object]$RootSchema,[string]$Reference)
    if ([string]::IsNullOrWhiteSpace($Reference) -or -not $Reference.StartsWith('#/')) { throw "Only local JSON Schema references are supported: $Reference" }
    $current = $RootSchema
    foreach ($rawPart in ($Reference.Substring(2) -split '/')) {
        $part = $rawPart.Replace('~1', '/').Replace('~0', '~')
        if (-not (Test-EcoHasProperty $current $part)) { throw "Unresolved local schema reference: $Reference" }
        $current = Get-EcoProperty $current $part
    }
    return $current
}
function Test-EcoSchemaVocabularyNode {
    param([object]$SchemaNode,[string]$Path,[System.Collections.ArrayList]$Errors)
    if ($null -eq $SchemaNode -or (Get-EcoJsonType $SchemaNode) -ne 'object') { $null = $Errors.Add("$($Path): schema node must be an object."); return }
    foreach ($key in (Get-EcoPropertyNames $SchemaNode)) {
        if ($script:EcoSupportedSchemaKeywords -notcontains $key) { $null = $Errors.Add("$($Path): unsupported JSON Schema keyword '$key' (fail-closed).") }
    }
    if (Test-EcoHasProperty $SchemaNode 'properties') {
        $properties = Get-EcoProperty $SchemaNode 'properties'
        foreach ($name in (Get-EcoPropertyNames $properties)) { Test-EcoSchemaVocabularyNode (Get-EcoProperty $properties $name) "$Path/properties/$name" $Errors }
    }
    if (Test-EcoHasProperty $SchemaNode '$defs') {
        $defs = Get-EcoProperty $SchemaNode '$defs'
        foreach ($name in (Get-EcoPropertyNames $defs)) { Test-EcoSchemaVocabularyNode (Get-EcoProperty $defs $name) ($Path + '/$defs/' + $name) $Errors }
    }
    if ((Test-EcoHasProperty $SchemaNode 'items') -and ((Get-EcoJsonType (Get-EcoProperty $SchemaNode 'items')) -eq 'object')) {
        Test-EcoSchemaVocabularyNode (Get-EcoProperty $SchemaNode 'items') "$Path/items" $Errors
    }
    if ((Test-EcoHasProperty $SchemaNode 'additionalProperties') -and ((Get-EcoJsonType (Get-EcoProperty $SchemaNode 'additionalProperties')) -eq 'object')) {
        Test-EcoSchemaVocabularyNode (Get-EcoProperty $SchemaNode 'additionalProperties') "$Path/additionalProperties" $Errors
    }
    if (Test-EcoHasProperty $SchemaNode 'allOf') {
        if ($SchemaNode -is [System.Collections.IDictionary]) { $items = $SchemaNode['allOf'] }
        else { $items = $SchemaNode.PSObject.Properties['allOf'].Value }
        $index = 0
        foreach ($subSchema in $items) {
            Test-EcoSchemaVocabularyNode $subSchema "$Path/allOf/$index" $Errors
            $index++
        }
    }
    foreach ($key in @('if','then')) {
        if (Test-EcoHasProperty $SchemaNode $key) { Test-EcoSchemaVocabularyNode (Get-EcoProperty $SchemaNode $key) "$Path/$key" $Errors }
    }
}
function Test-EcoTypeMatch {
    param([object]$Value,[string]$ExpectedType)
    $actual = Get-EcoJsonType $Value
    if ($ExpectedType -eq 'number') { return (($actual -eq 'integer') -or ($actual -eq 'number')) }
    if ($ExpectedType -eq 'integer') { return ($actual -eq 'integer') }
    return ($actual -eq $ExpectedType)
}
function Test-EcoJsonSchemaNode {
    param([AllowNull()][object]$Instance,[object]$SchemaNode,[object]$RootSchema,[string]$Path,[System.Collections.ArrayList]$Errors)
    if ($null -eq $SchemaNode -or (Get-EcoJsonType $SchemaNode) -ne 'object') { $null = $Errors.Add("$($Path): invalid schema node."); return }

    if (Test-EcoHasProperty $SchemaNode '$ref') {
        try {
            $target = Resolve-EcoJsonPointer $RootSchema ([string](Get-EcoProperty $SchemaNode '$ref'))
            Test-EcoJsonSchemaNode $Instance $target $RootSchema $Path $Errors
        } catch { $null = $Errors.Add("$($Path): $($_.Exception.Message)") }
    }
    if (Test-EcoHasProperty $SchemaNode 'type') {
        $types = @(Get-EcoProperty $SchemaNode 'type')
        $matches = $false
        foreach ($type in $types) { if (Test-EcoTypeMatch $Instance ([string]$type)) { $matches = $true; break } }
        if (-not $matches) { $null = $Errors.Add("$($Path): expected JSON type [$($types -join ', ')], got $(Get-EcoJsonType $Instance)."); return }
    }
    if (Test-EcoHasProperty $SchemaNode 'const') {
        if ((ConvertTo-EcosystemCanonicalJson (Get-EcoProperty $SchemaNode 'const')) -cne (ConvertTo-EcosystemCanonicalJson $Instance)) { $null = $Errors.Add("$($Path): value does not match const.") }
    }
    if (Test-EcoHasProperty $SchemaNode 'enum') {
        $found = $false
        foreach ($candidate in (Get-EcoProperty $SchemaNode 'enum')) {
            if ((ConvertTo-EcosystemCanonicalJson $candidate) -ceq (ConvertTo-EcosystemCanonicalJson $Instance)) { $found = $true; break }
        }
        if (-not $found) { $null = $Errors.Add("$($Path): value is not in the allowed enum.") }
    }

    $kind = Get-EcoJsonType $Instance
    if ($kind -eq 'string') {
        $length = ([string]$Instance).Length
        if ((Test-EcoHasProperty $SchemaNode 'minLength') -and $length -lt [int](Get-EcoProperty $SchemaNode 'minLength')) { $null = $Errors.Add("$($Path): string is shorter than minLength.") }
        if ((Test-EcoHasProperty $SchemaNode 'maxLength') -and $length -gt [int](Get-EcoProperty $SchemaNode 'maxLength')) { $null = $Errors.Add("$($Path): string exceeds maxLength.") }
        if (Test-EcoHasProperty $SchemaNode 'pattern') {
            try {
                $regex = [System.Text.RegularExpressions.Regex]::new([string](Get-EcoProperty $SchemaNode 'pattern'),[System.Text.RegularExpressions.RegexOptions]::CultureInvariant,[TimeSpan]::FromMilliseconds(250))
                if (-not $regex.IsMatch([string]$Instance)) { $null = $Errors.Add("$($Path): string does not match pattern.") }
            } catch { $null = $Errors.Add("$($Path): invalid or timed-out schema pattern.") }
        }
        if (Test-EcoHasProperty $SchemaNode 'format') {
            $format = [string](Get-EcoProperty $SchemaNode 'format')
            if ($format -eq 'date') {
                $parsedDate = [DateTime]::MinValue
                $ok = [DateTime]::TryParseExact([string]$Instance,'yyyy-MM-dd',[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::None,[ref]$parsedDate)
                if (-not $ok) { $null = $Errors.Add("$($Path): value is not a valid ISO calendar date.") }
            } elseif ($format -eq 'uri') {
                $parsedUri = $null
                if (-not [Uri]::TryCreate([string]$Instance,[UriKind]::Absolute,[ref]$parsedUri)) { $null = $Errors.Add("$($Path): value is not an absolute URI.") }
            } else { $null = $Errors.Add("$($Path): unsupported format '$format' (fail-closed).") }
        }
    }
    if (($kind -eq 'integer') -or ($kind -eq 'number')) {
        $numeric = [double]$Instance
        if ((Test-EcoHasProperty $SchemaNode 'minimum') -and $numeric -lt [double](Get-EcoProperty $SchemaNode 'minimum')) { $null = $Errors.Add("$($Path): number is below minimum.") }
        if ((Test-EcoHasProperty $SchemaNode 'maximum') -and $numeric -gt [double](Get-EcoProperty $SchemaNode 'maximum')) { $null = $Errors.Add("$($Path): number exceeds maximum.") }
    }
    if ($kind -eq 'array') {
        $count = @($Instance).Count
        if ((Test-EcoHasProperty $SchemaNode 'minItems') -and $count -lt [int](Get-EcoProperty $SchemaNode 'minItems')) { $null = $Errors.Add("$($Path): array has fewer than minItems.") }
        if ((Test-EcoHasProperty $SchemaNode 'maxItems') -and $count -gt [int](Get-EcoProperty $SchemaNode 'maxItems')) { $null = $Errors.Add("$($Path): array exceeds maxItems.") }
        if ((Get-EcoProperty $SchemaNode 'uniqueItems' $false) -eq $true) {
            $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
            for ($i = 0; $i -lt $count; $i++) {
                $key = ConvertTo-EcosystemCanonicalJson $Instance[$i]
                if (-not $seen.Add($key)) { $null = $Errors.Add("$($Path)[$i]: duplicate array item violates uniqueItems.") }
            }
        }
        if (Test-EcoHasProperty $SchemaNode 'items') {
            for ($i = 0; $i -lt $count; $i++) { Test-EcoJsonSchemaNode $Instance[$i] (Get-EcoProperty $SchemaNode 'items') $RootSchema "$Path[$i]" $Errors }
        }
    }
    if ($kind -eq 'object') {
        if (Test-EcoHasProperty $SchemaNode 'required') {
            foreach ($requiredName in (Get-EcoProperty $SchemaNode 'required')) {
                if (-not (Test-EcoHasProperty $Instance ([string]$requiredName))) { $null = $Errors.Add("$($Path): missing required property '$requiredName'.") }
            }
        }
        $properties = Get-EcoProperty $SchemaNode 'properties'
        $known = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        foreach ($name in (Get-EcoPropertyNames $properties)) {
            $null = $known.Add([string]$name)
            if (Test-EcoHasProperty $Instance $name) {
                $propertyValue = $null
                if ($Instance -is [System.Collections.IDictionary]) {
                    foreach ($key in $Instance.Keys) {
                        if ([string]$key -ceq $name) { $propertyValue = $Instance[$key]; break }
                    }
                } else {
                    foreach ($property in $Instance.PSObject.Properties) {
                        if ([string]$property.Name -ceq $name) { $propertyValue = $property.Value; break }
                    }
                }
                $propertySchema = Get-EcoProperty $properties $name
                Test-EcoJsonSchemaNode -Instance $propertyValue -SchemaNode $propertySchema -RootSchema $RootSchema -Path "$Path/$name" -Errors $Errors
            }
        }
        if (Test-EcoHasProperty $SchemaNode 'additionalProperties') {
            $additional = Get-EcoProperty $SchemaNode 'additionalProperties'
            foreach ($name in (Get-EcoPropertyNames $Instance)) {
                if (-not $known.Contains([string]$name)) {
                    if ($additional -is [bool]) {
                        if (-not $additional) { $null = $Errors.Add("$($Path): unknown property '$name' is forbidden.") }
                    } else { Test-EcoJsonSchemaNode (Get-EcoProperty $Instance $name) $additional $RootSchema "$Path/$name" $Errors }
                }
            }
        }
    }
    if (Test-EcoHasProperty $SchemaNode 'allOf') {
        foreach ($subSchema in (Get-EcoProperty $SchemaNode 'allOf')) { Test-EcoJsonSchemaNode $Instance $subSchema $RootSchema $Path $Errors }
    }
    if (Test-EcoHasProperty $SchemaNode 'if') {
        $probe = New-Object System.Collections.ArrayList
        Test-EcoJsonSchemaNode $Instance (Get-EcoProperty $SchemaNode 'if') $RootSchema $Path $probe
        if ($probe.Count -eq 0 -and (Test-EcoHasProperty $SchemaNode 'then')) { Test-EcoJsonSchemaNode $Instance (Get-EcoProperty $SchemaNode 'then') $RootSchema $Path $Errors }
    }
}
function Test-EcosystemJsonSchema {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][AllowNull()][object]$Instance,[Parameter(Mandatory=$true)][object]$Schema)
    $errors = New-Object System.Collections.ArrayList
    Test-EcoSchemaVocabularyNode $Schema '#' $errors
    if ($errors.Count -eq 0) { Test-EcoJsonSchemaNode $Instance $Schema $Schema '$' $errors }
    return [pscustomobject][ordered]@{ valid=($errors.Count -eq 0); errors=@($errors.ToArray()); validator='SHARNOU_OWNED_JSON_SCHEMA_2020_12_SUBSET_FAIL_CLOSED' }
}
function Get-EcoCampaignNodes {
    param([object]$Campaign)
    $nodes = New-Object System.Collections.ArrayList
    foreach ($milestone in (Get-EcoProperty $Campaign 'milestones' @())) {
        $null = $nodes.Add([pscustomobject]@{ id=[string](Get-EcoProperty $milestone 'id'); title=[string](Get-EcoProperty $milestone 'title'); dependsOn=@(Get-EcoProperty $milestone 'dependsOn' @()); scope='DGA'; source=$milestone })
    }
    foreach ($adapter in (Get-EcoProperty $Campaign 'workloadAdapters' @())) {
        $adapterId = [string](Get-EcoProperty $adapter 'adapterId')
        $sourceManifest = Get-EcoProperty $adapter 'sourceManifestSnapshot'
        if ($adapterId -eq 'gfx-campaign-v1' -and $null -ne $sourceManifest) { $workloadMilestones = @(Get-EcoProperty $sourceManifest 'milestones' @()) }
        else { $workloadMilestones = @(Get-EcoProperty $adapter 'milestones' @()) }
        foreach ($milestone in $workloadMilestones) {
            $null = $nodes.Add([pscustomobject]@{ id=[string](Get-EcoProperty $milestone 'id'); title=[string](Get-EcoProperty $milestone 'title'); dependsOn=@(Get-EcoProperty $milestone 'dependsOn' @()); scope=$adapterId; source=$milestone })
        }
    }
    return ,($nodes.ToArray())
}
function Get-EcosystemTopologicalOrder {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][object[]]$Nodes)
    $errors = New-Object System.Collections.ArrayList
    # JSON string identifiers are case-sensitive. Use ordinal dictionaries and
    # sets rather than PowerShell's default case-insensitive hashtables.
    $ordinal = [System.StringComparer]::Ordinal
    $byId = [System.Collections.Generic.Dictionary[string,object]]::new($ordinal)
    $indegree = [System.Collections.Generic.Dictionary[string,int]]::new($ordinal)
    $outgoing = [System.Collections.Generic.Dictionary[string,object]]::new($ordinal)
    foreach ($node in $Nodes) {
        $id = [string]$node.id
        if ([string]::IsNullOrWhiteSpace($id)) { $null = $errors.Add('Milestone ID is empty.'); continue }
        if ($byId.ContainsKey($id)) { $null = $errors.Add("Duplicate milestone ID '$id'."); continue }
        $byId.Add($id,$node)
        $indegree.Add($id,0)
        $outgoing.Add($id,(New-Object System.Collections.ArrayList))
    }
    foreach ($node in $Nodes) {
        $id = [string]$node.id
        if (-not $byId.ContainsKey($id)) { continue }
        $seenDependencies = [System.Collections.Generic.HashSet[string]]::new($ordinal)
        foreach ($dependencyValue in @($node.dependsOn)) {
            $dependency = [string]$dependencyValue
            if (-not $seenDependencies.Add($dependency)) { $null = $errors.Add("Milestone '$id' declares duplicate dependency '$dependency'."); continue }
            if ($dependency -ceq $id) { $null = $errors.Add("Milestone '$id' depends on itself."); continue }
            if (-not $byId.ContainsKey($dependency)) { $null = $errors.Add("Milestone '$id' has dangling dependency '$dependency'."); continue }
            $indegree[$id] = [int]$indegree[$id] + 1
            $null = $outgoing[$dependency].Add($id)
        }
    }
    if ($errors.Count -gt 0) { return [pscustomobject][ordered]@{ valid=$false; topologicalOrder=@(); errors=@($errors.ToArray()); nodeCount=$byId.Count } }
    $ready = New-Object System.Collections.ArrayList; $ordered = New-Object System.Collections.ArrayList
    foreach ($id in $indegree.Keys) { if ($indegree[$id] -eq 0) { $null = $ready.Add([string]$id) } }
    while ($ready.Count -gt 0) {
        $readyArray = [string[]]$ready.ToArray()
        [Array]::Sort($readyArray,$ordinal)
        $next = $readyArray[0]; [void]$ready.Remove($next); $null = $ordered.Add($next)
        $dependents = [string[]]$outgoing[$next].ToArray()
        [Array]::Sort($dependents,$ordinal)
        foreach ($dependent in $dependents) {
            $indegree[$dependent] = [int]$indegree[$dependent] - 1
            if ($indegree[$dependent] -eq 0) { $null = $ready.Add($dependent) }
        }
    }
    if ($ordered.Count -ne $byId.Count) {
        $remaining = [string[]]@($indegree.Keys | Where-Object { $indegree[$_] -gt 0 })
        [Array]::Sort($remaining,$ordinal)
        $null = $errors.Add("Dependency cycle detected among: $($remaining -join ', ').")
    }
    return [pscustomobject][ordered]@{ valid=($errors.Count -eq 0); topologicalOrder=@($ordered.ToArray()); errors=@($errors.ToArray()); nodeCount=$byId.Count }
}
function Get-EcosystemGitBlobSha1 {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][byte[]]$Bytes)
    $header = [System.Text.Encoding]::ASCII.GetBytes(('blob ' + [string]$Bytes.Length + [char]0))
    $buffer = New-Object byte[] ($header.Length + $Bytes.Length)
    [Array]::Copy($header,0,$buffer,0,$header.Length); [Array]::Copy($Bytes,0,$buffer,$header.Length,$Bytes.Length)
    $sha = [System.Security.Cryptography.SHA1]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($buffer)).Replace('-','').ToLowerInvariant()) } finally { $sha.Dispose() }
}
function Test-EcosystemGfxAdapter {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][object]$Adapter)
    $errors = New-Object System.Collections.ArrayList
    $sourceValidation = $null
    $expectedIds = @('GFX-0.1','GFX-0.2','GFX-0.3','GFX-0.4','GFX-0.5','GFX-0.6','GFX-A.1','GFX-A.2','GFX-A.3','GFX-0.7','GFX-0.8')
    $manifest = Get-EcoProperty $Adapter 'sourceManifestSnapshot'; $schema = Get-EcoProperty $Adapter 'sourceSchemaSnapshot'
    if ($null -eq $manifest -or $null -eq $schema) { $null = $errors.Add('GFX adapter must embed both pinned source manifest and source schema snapshots.') }
    else {
        $actualIds = @((Get-EcoProperty $manifest 'milestones' @()) | ForEach-Object { [string](Get-EcoProperty $_ 'id') })
        if (($actualIds -join '|') -cne ($expectedIds -join '|')) { $null = $errors.Add('GFX adapter does not preserve the exact eleven source milestone IDs and order.') }
        if ((@(Get-EcoProperty $Adapter 'sourceMilestoneIds' @()) -join '|') -cne ($expectedIds -join '|')) { $null = $errors.Add('GFX adapter sourceMilestoneIds do not match the pinned source manifest.') }
        foreach ($name in @('schemaVersion','campaignId','repository','defaultBranch','requestedMode','activation','executionPolicy','generationRequirements','milestones','globalAcceptance','continuousImprovement')) {
            if (-not (Test-EcoHasProperty $manifest $name)) { $null = $errors.Add("GFX source snapshot is missing '$name'.") }
        }
        foreach ($milestone in (Get-EcoProperty $manifest 'milestones' @())) {
            foreach ($name in @('id','dependsOn','allowedPaths','acceptanceGates','hardStops','requiresRealWindowsRuntimeEvidence','requiresPhysicalGpuEvidence','requiredOwnerDecisions')) {
                if (-not (Test-EcoHasProperty $milestone $name)) { $null = $errors.Add("GFX milestone '$(Get-EcoProperty $milestone 'id')' lost required gate field '$name'.") }
            }
            $milestonePaths = @(Get-EcoProperty $milestone 'allowedPaths' @())
            if ($milestonePaths.Count -eq 0) { $null = $errors.Add("GFX milestone '$(Get-EcoProperty $milestone 'id')' has no preserved allowed-path list.") }
            foreach ($allowedPath in $milestonePaths) {
                $pathText = [string]$allowedPath
                if ($pathText -cnotmatch '^(?!/)(?!.*\.\.)(?!.*:)[A-Za-z0-9._*/-]+\z') {
                    $null = $errors.Add("GFX milestone '$(Get-EcoProperty $milestone 'id')' contains an unsafe allowed path '$pathText'.")
                }
            }
        }
        if ((ConvertTo-EcosystemCanonicalJson (Get-EcoProperty $manifest 'continuousImprovement')) -cne (ConvertTo-EcosystemCanonicalJson (Get-EcoProperty $Adapter 'sourceContinuousImprovementPolicy'))) {
            $null = $errors.Add('GFX continuous-improvement policy differs from the pinned source snapshot.')
        }
        foreach ($flag in @('preserveSourceDependencies','preserveAllowedPaths','preservePhysicalGpuGates','preserveOwnerDecisionGates','preserveHardStops')) {
            if ((Get-EcoProperty $Adapter $flag) -ne $true) { $null = $errors.Add("GFX adapter must preserve $flag.") }
        }
        if ((Get-EcoProperty $Adapter 'sourceGitBlobSha') -cne '0797f2923ef2daf51d2ee6339111ab2ece7bf381') { $null = $errors.Add('GFX source manifest blob pin mismatch.') }
        if ((Get-EcoProperty $Adapter 'sourceSchemaGitBlobSha') -cne 'fd2bf0dfd47383dde6751ca4dfa35131e28331fa') { $null = $errors.Add('GFX source schema blob pin mismatch.') }
        if ((Get-EcoProperty $Adapter 'sourceHeadSha') -cne '9db82798bd3e4f97f16cbfa74baee85687932ce1') { $null = $errors.Add('GFX source head pin mismatch.') }
        $roundTrip = ConvertFrom-Json -InputObject (ConvertTo-EcosystemCanonicalJson $manifest) -AsHashtable -DateKind String -ErrorAction Stop
        if ((ConvertTo-EcosystemCanonicalJson $roundTrip) -cne (ConvertTo-EcosystemCanonicalJson $manifest)) { $null = $errors.Add('GFX source manifest canonical round-trip identity failed.') }
        $roundTripSchema = ConvertFrom-Json -InputObject (ConvertTo-EcosystemCanonicalJson $schema) -AsHashtable -DateKind String -ErrorAction Stop
        if ((ConvertTo-EcosystemCanonicalJson $roundTripSchema) -cne (ConvertTo-EcosystemCanonicalJson $schema)) { $null = $errors.Add('GFX source schema canonical round-trip identity failed.') }
        $sourceValidation = Test-EcosystemJsonSchema -Instance $manifest -Schema $schema
        foreach ($sourceError in $sourceValidation.errors) { $null = $errors.Add("GFX source manifest/schema validation: $sourceError") }
    }
    return [pscustomobject][ordered]@{
        valid=($errors.Count -eq 0); errors=@($errors.ToArray()); milestoneIds=@($expectedIds); milestoneCount=$expectedIds.Count
        qualification='STRUCTURAL_SNAPSHOT_AND_CANONICAL_ROUND_TRIP_ONLY'; sourceManifestSchemaValid=($null -ne $sourceValidation -and $sourceValidation.valid); liveSourceReFetch='NOT_RUN'; sourceSchemaStandardsExecution='NOT_RUN'
    }
}
function Get-EcoVerifiedApiSnapshot {
    param(
        [AllowNull()][object]$Snapshot,
        [string]$ExpectedRepository,
        [long]$ExpectedNumber,
        [ValidateSet('pull_request','workflow_run')][string]$SnapshotKind
    )
    $errors = New-Object System.Collections.ArrayList
    if ($null -eq $Snapshot) {
        $null = $errors.Add('Required independent API response snapshot is absent.')
        return [pscustomobject][ordered]@{ valid=$false; errors=@($errors.ToArray()); payload=$null; responseSha256='' }
    }

    $expectedSchema = 'sharnou.devagent.github-api-snapshot/1'
    $expectedSource = if ($SnapshotKind -eq 'pull_request') { 'GITHUB_PULL_REQUEST_API_SNAPSHOT' } else { 'GITHUB_ACTIONS_RUN_API_SNAPSHOT' }
    $expectedPath = if ($SnapshotKind -eq 'pull_request') { "pulls/$ExpectedNumber" } else { "actions/runs/$ExpectedNumber" }
    $expectedUrl = "https://api.github.com/repos/$ExpectedRepository/$expectedPath"

    if ((Get-EcoProperty $Snapshot 'schemaVersion') -cne $expectedSchema) { $null = $errors.Add('Unsupported API snapshot schema version.') }
    if ((Get-EcoProperty $Snapshot 'snapshotKind') -cne $SnapshotKind) { $null = $errors.Add('API snapshot kind mismatch.') }
    if ((Get-EcoProperty $Snapshot 'source') -cne $expectedSource) { $null = $errors.Add('API snapshot source type mismatch.') }
    if ((Get-EcoProperty $Snapshot 'repository') -cne $ExpectedRepository) { $null = $errors.Add('API snapshot repository mismatch.') }
    if ([long](Get-EcoProperty $Snapshot 'number' 0) -ne $ExpectedNumber) { $null = $errors.Add('API snapshot resource number mismatch.') }
    if ((Get-EcoProperty $Snapshot 'sourceUrl') -cne $expectedUrl) { $null = $errors.Add('API snapshot URL does not match the expected repository/resource endpoint.') }
    if ((Get-EcoProperty $Snapshot 'httpMethod') -cne 'GET') { $null = $errors.Add('API snapshot HTTP method must be GET; mutation methods are not accepted.') }
    if ([int](Get-EcoProperty $Snapshot 'responseStatus' 0) -ne 200) { $null = $errors.Add('API snapshot HTTP response status must be 200.') }

    $capturedAt = [string](Get-EcoProperty $Snapshot 'capturedAtUtc' '')
    $capturedTime = [DateTimeOffset]::MinValue
    if (-not [DateTimeOffset]::TryParse($capturedAt,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::AssumeUniversal,[ref]$capturedTime)) {
        $null = $errors.Add('API snapshot capture timestamp is missing or invalid.')
    }

    $responseBody = [string](Get-EcoProperty $Snapshot 'responseBody' '')
    if ([string]::IsNullOrWhiteSpace($responseBody)) {
        $null = $errors.Add('API snapshot response body is empty.')
        return [pscustomobject][ordered]@{ valid=$false; errors=@($errors.ToArray()); payload=$null; responseSha256='' }
    }
    if ($responseBody.Length -gt 1048576) { $null = $errors.Add('API snapshot response body exceeds the one-megabyte bound.') }

    $responseSha256 = ''
    try {
        $utf8 = New-Object System.Text.UTF8Encoding($false,$true)
        $responseBytes = $utf8.GetBytes($responseBody)
        if ($responseBytes.Length -gt 1048576) { $null = $errors.Add('API snapshot response body exceeds the one-megabyte UTF-8 byte bound.') }
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try { $responseSha256 = ([BitConverter]::ToString($sha.ComputeHash($responseBytes))).Replace('-','').ToLowerInvariant() }
        finally { $sha.Dispose() }
    } catch {
        $null = $errors.Add("API snapshot response body could not be hashed as strict UTF-8: $($_.Exception.Message)")
    }

    $declaredSha256 = [string](Get-EcoProperty $Snapshot 'responseSha256' '')
    if ($declaredSha256 -notmatch '^[0-9a-f]{64}$' -or $declaredSha256 -cne $responseSha256) {
        $null = $errors.Add('API snapshot response SHA-256 is missing, malformed, or differs from the response-body bytes.')
    }

    $payload = $null
    try {
        $responseUtf8 = New-Object System.Text.UTF8Encoding($false,$true)
        $responseBytes = $responseUtf8.GetBytes($responseBody)
        $payload = ConvertFrom-EcosystemJsonBytes -Bytes $responseBytes -MaximumBytes 1048576 -Label 'GitHub API response body'
    } catch {
        $null = $errors.Add("API snapshot response body is not strict JSON: $($_.Exception.Message)")
    }

    if ($null -ne $payload) {
        if ($SnapshotKind -eq 'pull_request') {
            if ([long](Get-EcoProperty $payload 'number' 0) -ne $ExpectedNumber) {
                $null = $errors.Add('Pull-request API payload number does not match its snapshot key.')
            }
            $baseRepository = Get-EcoProperty (Get-EcoProperty $payload 'base') 'repo'
            $headRepository = Get-EcoProperty (Get-EcoProperty $payload 'head') 'repo'
            if ((Get-EcoProperty $baseRepository 'full_name') -cne $ExpectedRepository) {
                $null = $errors.Add('Pull-request API base repository identity does not match the expected repository.')
            }
            $headRepositoryName = [string](Get-EcoProperty $headRepository 'full_name' '')
            if ($headRepositoryName -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') {
                $null = $errors.Add('Pull-request API head repository identity is missing or malformed.')
            }
        } else {
            if ([long](Get-EcoProperty $payload 'id' 0) -ne $ExpectedNumber) {
                $null = $errors.Add('Workflow-run API payload ID does not match its snapshot key.')
            }
            $repositoryName = [string](Get-EcoProperty (Get-EcoProperty $payload 'repository') 'full_name' '')
            if ($repositoryName -cne $ExpectedRepository) {
                $null = $errors.Add('Workflow-run API repository identity does not match the expected repository.')
            }
        }
    }
    return [pscustomobject][ordered]@{
        valid=($errors.Count -eq 0)
        errors=@($errors.ToArray())
        payload=$payload
        responseSha256=$responseSha256
        capturedAtUtc=$capturedAt
        sourceUrl=$expectedUrl
    }
}

function Test-EcosystemEvidenceObject {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object]$Evidence,
        [Parameter(Mandatory=$true)][string]$ExpectedRepository,
        [Parameter(Mandatory=$true)][int]$ExpectedNumber,
        [AllowNull()][object]$ReferenceSnapshot=$null,
        [AllowNull()][object]$WorkflowSnapshot=$null,
        [string[]]$RequiredArtifacts=@(),
        [string]$ExpectedHeadSha='',
        [bool]$RequireIndependentReview=$true,
        [bool]$RequireOwnerAcceptance=$true
    )
    $errors = New-Object System.Collections.ArrayList
    $stale = $false
    $workflowState = 'INCONCLUSIVE'
    $workflowCheck = $null

    if ((Get-EcoProperty $Evidence 'schemaVersion') -cne 'sharnou.devagent.ecosystem-pr-evidence/1') { $null = $errors.Add('Unsupported evidence schema version.') }
    if ((Get-EcoProperty $Evidence 'repository') -cne $ExpectedRepository) { $null = $errors.Add('Evidence repository identity mismatch.') }
    if ([int](Get-EcoProperty $Evidence 'number' 0) -ne $ExpectedNumber) { $null = $errors.Add('Evidence PR number mismatch.') }

    $referenceCheck = Get-EcoVerifiedApiSnapshot -Snapshot $ReferenceSnapshot -ExpectedRepository $ExpectedRepository -ExpectedNumber $ExpectedNumber -SnapshotKind 'pull_request'
    foreach ($message in $referenceCheck.errors) { $null = $errors.Add("PR reference snapshot: $message") }
    $referencePayload = $referenceCheck.payload
    $referenceHeadSha = ''
    $referenceBaseSha = ''
    $referenceHeadBranch = ''
    $referenceBaseBranch = ''
    $referenceState = ''
    $referenceDraft = $false
    $referenceMerged = $false

    if ($null -ne $referencePayload) {
        $referenceBase = Get-EcoProperty $referencePayload 'base'
        $referenceHead = Get-EcoProperty $referencePayload 'head'
        $referenceHeadSha = [string](Get-EcoProperty $referenceHead 'sha' '')
        $referenceBaseSha = [string](Get-EcoProperty $referenceBase 'sha' '')
        $referenceHeadBranch = [string](Get-EcoProperty $referenceHead 'ref' '')
        $referenceBaseBranch = [string](Get-EcoProperty $referenceBase 'ref' '')
        $referenceState = [string](Get-EcoProperty $referencePayload 'state' '')
        $referenceDraft = [bool](Get-EcoProperty $referencePayload 'draft' $false)
        $referenceMerged = [bool](Get-EcoProperty $referencePayload 'merged' $false)
    }

    if ((Get-EcoProperty $Evidence 'state') -cne $referenceState -or (Get-EcoProperty $Evidence 'draft') -ne $referenceDraft -or (Get-EcoProperty $Evidence 'merged') -ne $referenceMerged) {
        $null = $errors.Add('Evidence open/draft/merged state differs from the independently supplied PR API response.')
    }
    if ((Get-EcoProperty $Evidence 'baseBranch') -cne $referenceBaseBranch) { $null = $errors.Add('Evidence PR base branch differs from the PR API response.') }
    if ((Get-EcoProperty $Evidence 'baseSha') -cne $referenceBaseSha) { $null = $errors.Add('Evidence PR base SHA differs from the PR API response.') }
    if ((Get-EcoProperty $Evidence 'headBranch') -cne $referenceHeadBranch) { $null = $errors.Add('Evidence PR head branch differs from the PR API response.') }

    $headSha = [string](Get-EcoProperty $Evidence 'headSha' '')
    if ($headSha -notmatch '^[0-9a-f]{40}$' -or $referenceHeadSha -notmatch '^[0-9a-f]{40}$') {
        $null = $errors.Add('PR exact head SHA is missing or malformed.')
        $stale = $true
    } elseif ($headSha -cne $referenceHeadSha) {
        $null = $errors.Add('Evidence PR head SHA differs from the independently supplied current PR API response.')
        $stale = $true
    }
    if (-not [string]::IsNullOrWhiteSpace($ExpectedHeadSha) -and $referenceHeadSha -cne $ExpectedHeadSha) {
        $null = $errors.Add('Current PR head SHA differs from the exact head pinned by the workload milestone.')
        $stale = $true
    }
    foreach ($field in @('commitSha','testedHeadSha')) {
        $value = [string](Get-EcoProperty $Evidence $field '')
        if ($value -notmatch '^[0-9a-f]{40}$') {
            $null = $errors.Add("$field is missing or malformed.")
            $stale = $true
        } elseif ($value -cne $referenceHeadSha) {
            $null = $errors.Add("$field does not match the independently supplied PR API head.")
            $stale = $true
        }
    }

    $runId = [long](Get-EcoProperty $Evidence 'workflowRunId' 0)
    if ($runId -le 0) {
        $workflowState = 'NOT_RUN'
        $null = $errors.Add('Exact-head workflow run has not been captured.')
    } elseif ($null -eq $WorkflowSnapshot) {
        $workflowState = 'INCONCLUSIVE'
        $null = $errors.Add('Workflow-run API response snapshot is missing; status and head association are unverified.')
    } else {
        $workflowCheck = Get-EcoVerifiedApiSnapshot -Snapshot $WorkflowSnapshot -ExpectedRepository $ExpectedRepository -ExpectedNumber ([long]$runId) -SnapshotKind 'workflow_run'
        foreach ($message in $workflowCheck.errors) { $null = $errors.Add("Workflow-run snapshot: $message") }
        $workflowPayload = $workflowCheck.payload
        if ($null -eq $workflowPayload) {
            $workflowState = 'INCONCLUSIVE'
        } else {
            $runHeadSha = [string](Get-EcoProperty $workflowPayload 'head_sha' '')
            $runHeadBranch = [string](Get-EcoProperty $workflowPayload 'head_branch' '')
            $runStatus = ([string](Get-EcoProperty $workflowPayload 'status' '')).ToLowerInvariant()
            $runConclusion = ([string](Get-EcoProperty $workflowPayload 'conclusion' '')).ToLowerInvariant()
            $prHeadObject = Get-EcoProperty $referencePayload 'head'
            $prHeadRepository = Get-EcoProperty $prHeadObject 'repo'
            $workflowHeadRepository = Get-EcoProperty $workflowPayload 'head_repository'
            $prHeadRepositoryName = [string](Get-EcoProperty $prHeadRepository 'full_name' '')
            $workflowHeadRepositoryName = [string](Get-EcoProperty $workflowHeadRepository 'full_name' '')
            if ([string]::IsNullOrWhiteSpace($workflowHeadRepositoryName) -or $workflowHeadRepositoryName -cne $prHeadRepositoryName) {
                $workflowState = 'BLOCKED'
                $null = $errors.Add('Workflow-run head repository differs from the PR head repository.')
            } elseif ($runHeadBranch -cne $referenceHeadBranch) {
                $workflowState = 'BLOCKED'
                $null = $errors.Add('Workflow-run head branch differs from the PR source branch.')
            } elseif ($runHeadSha -cne $referenceHeadSha) {
                $workflowState = 'STALE'
                $stale = $true
                $null = $errors.Add('Workflow-run head SHA differs from the independently supplied PR head SHA.')
            } elseif (@('queued','requested','waiting','in_progress','pending') -contains $runStatus) {
                $workflowState = 'IN_PROGRESS'
                $null = $errors.Add('Exact-head workflow is still running and cannot qualify.')
            } elseif ($runStatus -eq 'completed' -and $runConclusion -eq 'success') {
                $workflowState = 'SUCCESS'
            } elseif ($runStatus -eq 'completed' -and @('failure','cancelled','timed_out','action_required','startup_failure','stale') -contains $runConclusion) {
                $workflowState = 'BLOCKED'
                $null = $errors.Add('Exact-head workflow completed without success.')
            } else {
                $workflowState = 'INCONCLUSIVE'
                $null = $errors.Add('Workflow status/conclusion is missing or not a recognized completed result.')
            }
        }
    }

    $totals = Get-EcoProperty $Evidence 'testTotals'
    $passed = [int](Get-EcoProperty $totals 'passed' -1)
    $failed = [int](Get-EcoProperty $totals 'failed' -1)
    $skipped = [int](Get-EcoProperty $totals 'skipped' -1)
    $total = [int](Get-EcoProperty $totals 'total' -1)
    if ($passed -le 0 -or $failed -ne 0 -or $skipped -ne 0 -or $total -ne ($passed + $failed + $skipped)) {
        $null = $errors.Add('Test totals are missing, inconsistent, failed, or include skipped assertions.')
    }

    $artifacts = @(Get-EcoProperty $Evidence 'artifacts' @())
    foreach ($requiredName in $RequiredArtifacts) {
        $matches = @($artifacts | Where-Object { (Get-EcoProperty $_ 'name') -ceq $requiredName })
        if ($matches.Count -eq 0) { $null = $errors.Add("Required artifact '$requiredName' is missing."); continue }
        $artifact = $matches[0]
        if ((Get-EcoProperty $artifact 'downloadState') -cne 'DOWNLOADED') { $null = $errors.Add("Required artifact '$requiredName' was not downloaded.") }
        $digest = [string](Get-EcoProperty $artifact 'sha256' '')
        $verified = [string](Get-EcoProperty $artifact 'verifiedSha256' '')
        if ($digest -notmatch '^[0-9a-f]{64}$' -or $verified -notmatch '^[0-9a-f]{64}$' -or $digest -cne $verified) {
            $null = $errors.Add("Required artifact '$requiredName' has a missing, malformed, or mismatched SHA-256 digest.")
        }
    }

    if ($RequireIndependentReview) {
        $review = Get-EcoProperty $Evidence 'independentReview'
        if ((Get-EcoProperty $review 'status') -cne 'PASS' -or (Get-EcoProperty $review 'reviewedHeadSha') -cne $referenceHeadSha) {
            $null = $errors.Add('Independent review is absent, non-passing, or bound to another exact PR head.')
        }
        $reviewDigest = [string](Get-EcoProperty $review 'reportSha256' '')
        $verifiedReviewDigest = [string](Get-EcoProperty $review 'verifiedReportSha256' '')
        if ($reviewDigest -notmatch '^[0-9a-f]{64}$' -or $verifiedReviewDigest -cne $reviewDigest) {
            $null = $errors.Add('Independent review report digest is missing or mismatched.')
        }
    }

    $ownerAcceptancePending = $false
    if ($RequireOwnerAcceptance) {
        $acceptance = Get-EcoProperty $Evidence 'ownerAcceptance'
        if ((Get-EcoProperty $acceptance 'status') -cne 'RECORDED' -or (Get-EcoProperty $acceptance 'acceptedHeadSha') -cne $referenceHeadSha) {
            $ownerAcceptancePending = $true
        } else {
            $sourceUrl = [string](Get-EcoProperty $acceptance 'sourceRecordUrl' '')
            $parsedUrl = $null
            if (-not [Uri]::TryCreate($sourceUrl,[UriKind]::Absolute,[ref]$parsedUrl) -or $parsedUrl.Scheme -cne 'https' -or $parsedUrl.Host -cne 'github.com') {
                $null = $errors.Add('Recorded owner acceptance must reference an HTTPS GitHub record.')
            }
        }
    }

    $status = 'ACCEPTED'
    if (-not $referenceCheck.valid) { $status = 'BLOCKED' }
    elseif ($stale) { $status = 'STALE' }
    elseif (@('NOT_RUN','IN_PROGRESS','INCONCLUSIVE','BLOCKED') -contains $workflowState) { $status = $workflowState }
    elseif ($errors.Count -gt 0) { $status = 'BLOCKED' }
    else {
        # DGA-0.2 validates supplied PR/workflow snapshots, but it does not fetch or
        # verify GitHub review records or owner-acceptance comments. Never promote
        # a self-reported review/acceptance envelope to ACCEPTED at this layer.
        $status = 'OWNER_REVIEW'
    }

    return [pscustomobject][ordered]@{
        valid=($errors.Count -eq 0)
        status=$status
        qualificationBoundary='REVIEW_AND_OWNER_API_PROVENANCE_PENDING'
        errors=@($errors.ToArray())
        repository=$ExpectedRepository
        number=$ExpectedNumber
        exactHeadSha=$referenceHeadSha
        workflowRunId=$runId
        workflowState=$workflowState
        referenceSnapshotSha256=$referenceCheck.responseSha256
        workflowSnapshotSha256=$(if ($null -ne $WorkflowSnapshot -and $null -ne $workflowCheck) { $workflowCheck.responseSha256 } else { '' })
        passed=$passed
        failed=$failed
        skipped=$skipped
        artifactCount=$artifacts.Count
        independentReviewRequired=$RequireIndependentReview
        ownerAcceptanceRequired=$RequireOwnerAcceptance
        ownerAcceptancePending=$ownerAcceptancePending
        sourceRetrievalPerformed='NO_NETWORK_READS_IN_DGA_0_2'
    }
}
function Test-EcosystemCampaignObject {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][object]$Campaign,[Parameter(Mandatory=$true)][object]$Schema)
    $schemaResult = Test-EcosystemJsonSchema -Instance $Campaign -Schema $Schema
    $errors = New-Object System.Collections.ArrayList
    foreach ($message in $schemaResult.errors) { $null = $errors.Add([string]$message) }
    $repositories = @((Get-EcoProperty $Campaign 'repositoryPins' @()) | ForEach-Object { [string](Get-EcoProperty $_ 'repository') })
    if ($repositories.Count -ne 4 -or @($repositories | Select-Object -Unique).Count -ne 4) { $null = $errors.Add('Exactly four unique repository pins are required.') }
    foreach ($repository in @('Sharnou/Sharnou-Compiler','Sharnou/Sharnou-IDE','Sharnou/Sharnou-Engine','Sharnou/Honour-War')) {
        if ($repositories -cnotcontains $repository) { $null = $errors.Add("Missing repository pin: $repository.") }
    }
    $policy = Get-EcoProperty $Campaign 'executionPolicy'
    foreach ($pair in @(@('directDefaultBranchWrites',$false),@('arbitraryCommands',$false),@('automaticMerge',$false),@('automaticRelease',$false),@('downloadedExecutableExecution',$false),@('credentialsInPromptsOrModelContext',$false),@('signupRequired',$false),@('failClosedOnUnknownSchemaOrCapability',$true))) {
        if ((Get-EcoProperty $policy $pair[0]) -ne $pair[1]) { $null = $errors.Add("Execution policy invariant failed: $($pair[0]).") }
    }
    foreach ($name in @('modelFacingProcessExecution','autonomousGitHubWrites')) { if ((Get-EcoProperty $policy $name) -cne 'DISABLED') { $null = $errors.Add("$name must remain DISABLED.") } }
    $adapterIds = @((Get-EcoProperty $Campaign 'workloadAdapters' @()) | ForEach-Object { [string](Get-EcoProperty $_ 'adapterId') })
    foreach ($requiredAdapter in @('gfx-campaign-v1','pixel-art-engine-v1','hybrid-25d-engine-v1','sharnou-engine-ide-honourwar-v1')) {
        if ($adapterIds -cnotcontains $requiredAdapter) { $null = $errors.Add("Required workload adapter is missing: $requiredAdapter.") }
    }
    $gfx = @((Get-EcoProperty $Campaign 'workloadAdapters' @()) | Where-Object { (Get-EcoProperty $_ 'adapterId') -ceq 'gfx-campaign-v1' }) | Select-Object -First 1
    if ($null -ne $gfx) { $gfxResult = Test-EcosystemGfxAdapter -Adapter $gfx; foreach ($message in $gfxResult.errors) { $null = $errors.Add("GFX adapter: $message") } }
    $pixel = @((Get-EcoProperty $Campaign 'workloadAdapters' @()) | Where-Object { (Get-EcoProperty $_ 'adapterId') -ceq 'pixel-art-engine-v1' }) | Select-Object -First 1
    $pixelIds = @((Get-EcoProperty $pixel 'milestones' @()) | ForEach-Object { [string](Get-EcoProperty $_ 'id') })
    if (($pixelIds -join '|') -cne 'PA-0.1|PA-0.2|PA-0.3|PA-0.4|PA-0.5|PA-0.6') { $null = $errors.Add('Pixel Art adapter must preserve PA-0.1 through PA-0.6 as a separate track.') }
    $hybrid = @((Get-EcoProperty $Campaign 'workloadAdapters' @()) | Where-Object { (Get-EcoProperty $_ 'adapterId') -ceq 'hybrid-25d-engine-v1' }) | Select-Object -First 1
    $hybridIds = @((Get-EcoProperty $hybrid 'milestones' @()) | ForEach-Object { [string](Get-EcoProperty $_ 'id') })
    if (($hybridIds -join '|') -cne 'H25-0.1|H25-0.2|H25-0.3|H25-0.4|H25-0.5|H25-0.6') { $null = $errors.Add('Hybrid 2.5D adapter must preserve H25-0.1 through H25-0.6 as a separate track.') }
    $nodes = Get-EcoCampaignNodes $Campaign
    $dag = Get-EcosystemTopologicalOrder -Nodes $nodes
    foreach ($message in $dag.errors) { $null = $errors.Add([string]$message) }
    return [pscustomobject][ordered]@{
        valid=($errors.Count -eq 0); errors=@($errors.ToArray()); milestoneCount=$nodes.Count
        dgaMilestoneCount=@((Get-EcoProperty $Campaign 'milestones' @())).Count
        workloadMilestoneCount=$nodes.Count - @((Get-EcoProperty $Campaign 'milestones' @())).Count
        topologicalOrder=@($dag.topologicalOrder); schemaValidator=$schemaResult.validator
        gfxAdapter=$(if ($null -ne $gfx) { $gfxResult } else { $null })
    }
}
function Get-EcosystemCampaignPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object]$Campaign,
        [Parameter(Mandatory=$true)][object]$Validation,
        [object[]]$EvidenceRecords=@(),
        [object[]]$ReferenceSnapshots=@(),
        [object[]]$WorkflowSnapshots=@()
    )
    if (-not $Validation.valid) { throw 'Cannot plan an invalid ecosystem campaign.' }
    # Reject ambiguous records before any readiness calculation.
    $evidenceKeys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($record in $EvidenceRecords) {
        $key = ([string](Get-EcoProperty $record 'repository')) + '|' + [string](Get-EcoProperty $record 'number')
        if (-not $evidenceKeys.Add($key)) { throw "Duplicate evidence record for $key." }
    }
    $referenceKeys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($snapshot in $ReferenceSnapshots) {
        $key = ([string](Get-EcoProperty $snapshot 'repository')) + '|' + [string](Get-EcoProperty $snapshot 'number') + '|' + [string](Get-EcoProperty $snapshot 'snapshotKind')
        if (-not $referenceKeys.Add($key)) { throw "Duplicate PR reference snapshot for $key." }
    }
    $workflowKeys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($snapshot in $WorkflowSnapshots) {
        $key = ([string](Get-EcoProperty $snapshot 'repository')) + '|' + [string](Get-EcoProperty $snapshot 'number') + '|' + [string](Get-EcoProperty $snapshot 'snapshotKind')
        if (-not $workflowKeys.Add($key)) { throw "Duplicate workflow snapshot for $key." }
    }

    $nodeResult = Get-EcoCampaignNodes $Campaign
    $nodes = @($nodeResult)
    $ordinal = [System.StringComparer]::Ordinal
    $nodeById = [System.Collections.Generic.Dictionary[string,object]]::new($ordinal)
    foreach ($node in $nodes) { $nodeById.Add([string]$node.id,$node) }
    $accepted = [System.Collections.Generic.Dictionary[string,bool]]::new($ordinal)
    $items = New-Object System.Collections.ArrayList

    $gfxAdapter = @((Get-EcoProperty $Campaign 'workloadAdapters' @()) | Where-Object { (Get-EcoProperty $_ 'adapterId') -ceq 'gfx-campaign-v1' }) | Select-Object -First 1
    $gfxRepository = [string](Get-EcoProperty (Get-EcoProperty $gfxAdapter 'sourceManifestSnapshot') 'repository' '')

    foreach ($id in $Validation.topologicalOrder) {
        if (-not $nodeById.ContainsKey($id)) { continue }
        $node = $nodeById[$id]
        $source = $node.source
        $scope = [string]$node.scope
        $dependenciesAccepted = $true
        foreach ($dep in @($node.dependsOn)) {
            if (-not $accepted.ContainsKey([string]$dep) -or -not $accepted[[string]$dep]) { $dependenciesAccepted = $false }
        }

        $state = 'NOT_RUN'
        $reasons = New-Object System.Collections.ArrayList
        if (-not $dependenciesAccepted) {
            $state = 'DEFERRED'
            $null = $reasons.Add('One or more predecessor milestones lack qualified exact-head acceptance evidence.')
        } else {
            $candidateRecords = New-Object System.Collections.ArrayList
            $referenceOnlyCount = 0
            $expectedHeadSha = ''

            if ($scope -ceq 'DGA') {
                foreach ($record in @(Get-EcoProperty $source 'records' @())) {
                    if ((Get-EcoProperty $record 'kind') -cne 'pull_request') { continue }
                    if (Test-EcoHasProperty $record 'role') { $referenceOnlyCount++; continue }
                    $null = $candidateRecords.Add($record)
                }
            } elseif ($scope -ceq 'gfx-campaign-v1') {
                $gfxPrNumber = [int](Get-EcoProperty $source 'existingPullRequest' 0)
                if ($gfxPrNumber -gt 0) {
                    $null = $candidateRecords.Add([pscustomobject]@{ repository=$gfxRepository; number=$gfxPrNumber })
                    $expectedHeadSha = [string](Get-EcoProperty $source 'sourceHeadSha' '')
                }
            }

            $declaredStatus = [string](Get-EcoProperty $source 'status' '')
            if ($declaredStatus -ceq 'CANDIDATE_SEQUENCE_INCOMPLETE') {
                $state = 'INCONCLUSIVE'
                $null = $reasons.Add('The declared implementation candidate sequence is incomplete; one component PR cannot qualify the whole milestone.')
            } elseif ($candidateRecords.Count -gt 0) {
                $checks = New-Object System.Collections.ArrayList
                $missingEvidence = $false
                foreach ($candidateRecord in $candidateRecords) {
                    $expectedRepository = [string](Get-EcoProperty $candidateRecord 'repository' '')
                    $expectedNumber = [int](Get-EcoProperty $candidateRecord 'number' 0)
                    $evidenceMatches = @($EvidenceRecords | Where-Object {
                        (Get-EcoProperty $_ 'repository') -ceq $expectedRepository -and [int](Get-EcoProperty $_ 'number' 0) -eq $expectedNumber
                    })
                    if ($evidenceMatches.Count -eq 0) {
                        $missingEvidence = $true
                        $null = $reasons.Add("Required candidate PR $expectedRepository#$expectedNumber has no exact-head evidence record.")
                        continue
                    }
                    $candidate = $evidenceMatches[0]
                    $referenceMatches = @($ReferenceSnapshots | Where-Object {
                        (Get-EcoProperty $_ 'repository') -ceq $expectedRepository -and [int](Get-EcoProperty $_ 'number' 0) -eq $expectedNumber -and (Get-EcoProperty $_ 'snapshotKind') -ceq 'pull_request'
                    })
                    $referenceSnapshot = if ($referenceMatches.Count -gt 0) { $referenceMatches[0] } else { $null }
                    $workflowRunId = [long](Get-EcoProperty $candidate 'workflowRunId' 0)
                    $workflowSnapshot = $null
                    if ($workflowRunId -gt 0) {
                        $workflowMatches = @($WorkflowSnapshots | Where-Object {
                            (Get-EcoProperty $_ 'repository') -ceq $expectedRepository -and [long](Get-EcoProperty $_ 'number' 0) -eq $workflowRunId -and (Get-EcoProperty $_ 'snapshotKind') -ceq 'workflow_run'
                        })
                        if ($workflowMatches.Count -gt 0) { $workflowSnapshot = $workflowMatches[0] }
                    }
                    $candidateExpectedHead = if ($scope -ceq 'gfx-campaign-v1') { $expectedHeadSha } else { '' }
                    $check = Test-EcosystemEvidenceObject -Evidence $candidate -ExpectedRepository $expectedRepository -ExpectedNumber $expectedNumber -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot -RequiredArtifacts @((Get-EcoProperty $candidate 'requiredArtifacts' @())) -ExpectedHeadSha $candidateExpectedHead -RequireIndependentReview $true -RequireOwnerAcceptance $true
                    $null = $checks.Add($check)
                    foreach ($message in $check.errors) { $null = $reasons.Add("${expectedRepository}#${expectedNumber}: $message") }
                }
                if (@($checks | Where-Object { $_.status -eq 'BLOCKED' }).Count -gt 0) {
                    $state = 'BLOCKED'
                } elseif (@($checks | Where-Object { $_.status -eq 'STALE' }).Count -gt 0) {
                    $state = 'STALE'
                } elseif (@($checks | Where-Object { $_.status -eq 'IN_PROGRESS' }).Count -gt 0) {
                    $state = 'IN_PROGRESS'
                } elseif ($missingEvidence) {
                    $state = 'NOT_RUN'
                } elseif (@($checks | Where-Object { $_.status -eq 'NOT_RUN' }).Count -gt 0) {
                    $state = 'NOT_RUN'
                } elseif (@($checks | Where-Object { $_.status -eq 'INCONCLUSIVE' }).Count -gt 0) {
                    $state = 'INCONCLUSIVE'
                } elseif (@($checks | Where-Object { $_.status -eq 'OWNER_REVIEW' }).Count -gt 0) {
                    $state = 'OWNER_REVIEW'
                } elseif (@($checks | Where-Object { $_.status -ne 'ACCEPTED' }).Count -eq 0) {
                    $state = 'ACCEPTED'
                } else {
                    $state = 'INCONCLUSIVE'
                    $null = $reasons.Add('Candidate PR evidence set could not be reduced to one recognized qualification state.')
                }
            } elseif ($referenceOnlyCount -gt 0) {
                $state = 'INCONCLUSIVE'
                $null = $reasons.Add('Only specialized or reference-only PR records exist; no universal candidate PR is declared for this milestone.')
            } else {
                $state = 'READY'
                $null = $reasons.Add('Predecessors are evidence-qualified; no implementation candidate is recorded yet.')
            }
        }

        $accepted[$id] = ($state -eq 'ACCEPTED')
        $null = $items.Add([pscustomobject][ordered]@{
            id=[string]$node.id
            title=[string]$node.title
            scope=$scope
            declaredStatus=[string](Get-EcoProperty $source 'status' '')
            state=$state
            dependencies=@($node.dependsOn)
            reasons=@($reasons.ToArray())
        })
    }

    $itemArray = @($items.ToArray())
    return [pscustomobject][ordered]@{
        schemaVersion='sharnou.devagent.ecosystem-plan/1'
        campaignId=[string](Get-EcoProperty $Campaign 'campaignId')
        campaignState='DECLARATIVE_PLANNING_AND_EVIDENCE_VALIDATION'
        topologicalOrder=@($Validation.topologicalOrder)
        readyMilestones=@($itemArray | Where-Object { $_.state -eq 'READY' } | ForEach-Object { $_.id })
        acceptedMilestones=@($itemArray | Where-Object { $_.state -eq 'ACCEPTED' } | ForEach-Object { $_.id })
        deferredMilestones=@($itemArray | Where-Object { $_.state -eq 'DEFERRED' } | ForEach-Object { $_.id })
        dgaMilestones=@($itemArray | Where-Object { $_.scope -ceq 'DGA' })
        workloadMilestones=@($itemArray | Where-Object { $_.scope -cne 'DGA' })
        milestones=$itemArray
        evidenceRecordCount=@($EvidenceRecords).Count
        referenceSnapshotCount=@($ReferenceSnapshots).Count
        workflowSnapshotCount=@($WorkflowSnapshots).Count
        executionState='DISABLED'
    }
}
Export-ModuleMember -Function Test-EcosystemJsonSchema,Test-EcosystemCampaignObject,Test-EcosystemGfxAdapter,Test-EcosystemEvidenceObject,Get-EcoVerifiedApiSnapshot,Get-EcosystemTopologicalOrder,Get-EcosystemCampaignPlan,ConvertTo-EcosystemCanonicalJson,ConvertFrom-EcosystemJsonBytes,Read-EcosystemJsonFile,Get-EcosystemGitBlobSha1
)
    switch ($Element.ValueKind) {
        Object {
            # A case-sensitive ordered dictionary preserves JSON member identity.
            # Duplicate decoded property names are rejected before any value can
            # overwrite another member in a PowerShell map.
            $properties = [System.Collections.Specialized.OrderedDictionary]::new([System.StringComparer]::Ordinal)
            foreach ($property in $Element.EnumerateObject()) {
                $name = [string]$property.Name
                if ($properties.Contains($name)) {
                    throw "Duplicate JSON property '$name' at $Path."
                }
                $escapedName = $name.Replace('~','~0').Replace('/','~1')
                $childPath = "$Path/$escapedName"
                $child = ConvertFrom-EcoStrictJsonElement -Element $property.Value -Path $childPath
                $properties.Add($name,$child)
            }
            return $properties
        }
        Array {
            $items = New-Object System.Collections.ArrayList
            $index = 0
            foreach ($item in $Element.EnumerateArray()) {
                $child = ConvertFrom-EcoStrictJsonElement -Element $item -Path "$Path[$index]"
                $null = $items.Add($child)
                $index++
            }
            return ,($items.ToArray())
        }
        String { return $Element.GetString() }
        Number {
            [long]$integerValue = 0
            if ($Element.TryGetInt64([ref]$integerValue)) { return $integerValue }
            [decimal]$decimalValue = 0
            if ($Element.TryGetDecimal([ref]$decimalValue)) { return $decimalValue }
            [double]$numberValue = 0
            if ($Element.TryGetDouble([ref]$numberValue) -and -not [double]::IsNaN($numberValue) -and -not [double]::IsInfinity($numberValue)) {
                return $numberValue
            }
            throw "JSON number is outside the supported numeric range at $Path."
        }
        True { return $true }
        False { return $false }
        Null { return $null }
        default { throw "Unsupported JSON token '$($Element.ValueKind)' at $Path." }
    }
}
function ConvertFrom-EcosystemJsonBytes {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][byte[]]$Bytes,[int]$MaximumBytes=1048576,[string]$Label='JSON input')
    if ($Bytes.Length -gt $MaximumBytes) { throw "$Label exceeds the configured byte limit." }
    if ($Bytes.Length -ge 3 -and $Bytes[0] -eq 0xEF -and $Bytes[1] -eq 0xBB -and $Bytes[2] -eq 0xBF) { throw "$Label must be UTF-8 without a BOM." }
    $utf8 = New-Object System.Text.UTF8Encoding($false, $true)
    try { $text = $utf8.GetString($Bytes) } catch { throw "$Label contains malformed UTF-8: $($_.Exception.Message)" }

    # System.Text.Json rejects comments and trailing commas by default. The
    # independent element walk below additionally rejects duplicate member
    # names (including escaped-name aliases) before constructing dictionaries.
    $options = [System.Text.Json.JsonDocumentOptions]::new()
    $options.AllowTrailingCommas = $false
    $options.CommentHandling = [System.Text.Json.JsonCommentHandling]::Disallow
    $options.MaxDepth = 256
    $document = $null
    try {
        $document = [System.Text.Json.JsonDocument]::Parse($text,$options)
        return (ConvertFrom-EcoStrictJsonElement -Element $document.RootElement -Path '
function Read-EcosystemJsonFile {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string]$Path,[int]$MaximumBytes=1048576)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Input file not found: $Path" }
    $item = Get-Item -LiteralPath $Path
    if ($item.Length -gt $MaximumBytes) { throw "Input file exceeds the configured byte limit: $Path" }
    $bytes = [System.IO.File]::ReadAllBytes($item.FullName)
    return (ConvertFrom-EcosystemJsonBytes -Bytes $bytes -MaximumBytes $MaximumBytes -Label $item.Name)
}
function Resolve-EcoJsonPointer {
    param([object]$RootSchema,[string]$Reference)
    if ([string]::IsNullOrWhiteSpace($Reference) -or -not $Reference.StartsWith('#/')) { throw "Only local JSON Schema references are supported: $Reference" }
    $current = $RootSchema
    foreach ($rawPart in ($Reference.Substring(2) -split '/')) {
        $part = $rawPart.Replace('~1', '/').Replace('~0', '~')
        if (-not (Test-EcoHasProperty $current $part)) { throw "Unresolved local schema reference: $Reference" }
        $current = Get-EcoProperty $current $part
    }
    return $current
}
function Test-EcoSchemaVocabularyNode {
    param([object]$SchemaNode,[string]$Path,[System.Collections.ArrayList]$Errors)
    if ($null -eq $SchemaNode -or (Get-EcoJsonType $SchemaNode) -ne 'object') { $null = $Errors.Add("$($Path): schema node must be an object."); return }
    foreach ($key in (Get-EcoPropertyNames $SchemaNode)) {
        if ($script:EcoSupportedSchemaKeywords -notcontains $key) { $null = $Errors.Add("$($Path): unsupported JSON Schema keyword '$key' (fail-closed).") }
    }
    if (Test-EcoHasProperty $SchemaNode 'properties') {
        $properties = Get-EcoProperty $SchemaNode 'properties'
        foreach ($name in (Get-EcoPropertyNames $properties)) { Test-EcoSchemaVocabularyNode (Get-EcoProperty $properties $name) "$Path/properties/$name" $Errors }
    }
    if (Test-EcoHasProperty $SchemaNode '$defs') {
        $defs = Get-EcoProperty $SchemaNode '$defs'
        foreach ($name in (Get-EcoPropertyNames $defs)) { Test-EcoSchemaVocabularyNode (Get-EcoProperty $defs $name) ($Path + '/$defs/' + $name) $Errors }
    }
    if ((Test-EcoHasProperty $SchemaNode 'items') -and ((Get-EcoJsonType (Get-EcoProperty $SchemaNode 'items')) -eq 'object')) {
        Test-EcoSchemaVocabularyNode (Get-EcoProperty $SchemaNode 'items') "$Path/items" $Errors
    }
    if ((Test-EcoHasProperty $SchemaNode 'additionalProperties') -and ((Get-EcoJsonType (Get-EcoProperty $SchemaNode 'additionalProperties')) -eq 'object')) {
        Test-EcoSchemaVocabularyNode (Get-EcoProperty $SchemaNode 'additionalProperties') "$Path/additionalProperties" $Errors
    }
    if (Test-EcoHasProperty $SchemaNode 'allOf') {
        if ($SchemaNode -is [System.Collections.IDictionary]) { $items = $SchemaNode['allOf'] }
        else { $items = $SchemaNode.PSObject.Properties['allOf'].Value }
        $index = 0
        foreach ($subSchema in $items) {
            Test-EcoSchemaVocabularyNode $subSchema "$Path/allOf/$index" $Errors
            $index++
        }
    }
    foreach ($key in @('if','then')) {
        if (Test-EcoHasProperty $SchemaNode $key) { Test-EcoSchemaVocabularyNode (Get-EcoProperty $SchemaNode $key) "$Path/$key" $Errors }
    }
}
function Test-EcoTypeMatch {
    param([object]$Value,[string]$ExpectedType)
    $actual = Get-EcoJsonType $Value
    if ($ExpectedType -eq 'number') { return (($actual -eq 'integer') -or ($actual -eq 'number')) }
    if ($ExpectedType -eq 'integer') { return ($actual -eq 'integer') }
    return ($actual -eq $ExpectedType)
}
function Test-EcoJsonSchemaNode {
    param([AllowNull()][object]$Instance,[object]$SchemaNode,[object]$RootSchema,[string]$Path,[System.Collections.ArrayList]$Errors)
    if ($null -eq $SchemaNode -or (Get-EcoJsonType $SchemaNode) -ne 'object') { $null = $Errors.Add("$($Path): invalid schema node."); return }

    if (Test-EcoHasProperty $SchemaNode '$ref') {
        try {
            $target = Resolve-EcoJsonPointer $RootSchema ([string](Get-EcoProperty $SchemaNode '$ref'))
            Test-EcoJsonSchemaNode $Instance $target $RootSchema $Path $Errors
        } catch { $null = $Errors.Add("$($Path): $($_.Exception.Message)") }
    }
    if (Test-EcoHasProperty $SchemaNode 'type') {
        $types = @(Get-EcoProperty $SchemaNode 'type')
        $matches = $false
        foreach ($type in $types) { if (Test-EcoTypeMatch $Instance ([string]$type)) { $matches = $true; break } }
        if (-not $matches) { $null = $Errors.Add("$($Path): expected JSON type [$($types -join ', ')], got $(Get-EcoJsonType $Instance)."); return }
    }
    if (Test-EcoHasProperty $SchemaNode 'const') {
        if ((ConvertTo-EcosystemCanonicalJson (Get-EcoProperty $SchemaNode 'const')) -cne (ConvertTo-EcosystemCanonicalJson $Instance)) { $null = $Errors.Add("$($Path): value does not match const.") }
    }
    if (Test-EcoHasProperty $SchemaNode 'enum') {
        $found = $false
        foreach ($candidate in (Get-EcoProperty $SchemaNode 'enum')) {
            if ((ConvertTo-EcosystemCanonicalJson $candidate) -ceq (ConvertTo-EcosystemCanonicalJson $Instance)) { $found = $true; break }
        }
        if (-not $found) { $null = $Errors.Add("$($Path): value is not in the allowed enum.") }
    }

    $kind = Get-EcoJsonType $Instance
    if ($kind -eq 'string') {
        $length = ([string]$Instance).Length
        if ((Test-EcoHasProperty $SchemaNode 'minLength') -and $length -lt [int](Get-EcoProperty $SchemaNode 'minLength')) { $null = $Errors.Add("$($Path): string is shorter than minLength.") }
        if ((Test-EcoHasProperty $SchemaNode 'maxLength') -and $length -gt [int](Get-EcoProperty $SchemaNode 'maxLength')) { $null = $Errors.Add("$($Path): string exceeds maxLength.") }
        if (Test-EcoHasProperty $SchemaNode 'pattern') {
            try {
                $regex = [System.Text.RegularExpressions.Regex]::new([string](Get-EcoProperty $SchemaNode 'pattern'),[System.Text.RegularExpressions.RegexOptions]::CultureInvariant,[TimeSpan]::FromMilliseconds(250))
                if (-not $regex.IsMatch([string]$Instance)) { $null = $Errors.Add("$($Path): string does not match pattern.") }
            } catch { $null = $Errors.Add("$($Path): invalid or timed-out schema pattern.") }
        }
        if (Test-EcoHasProperty $SchemaNode 'format') {
            $format = [string](Get-EcoProperty $SchemaNode 'format')
            if ($format -eq 'date') {
                $parsedDate = [DateTime]::MinValue
                $ok = [DateTime]::TryParseExact([string]$Instance,'yyyy-MM-dd',[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::None,[ref]$parsedDate)
                if (-not $ok) { $null = $Errors.Add("$($Path): value is not a valid ISO calendar date.") }
            } elseif ($format -eq 'uri') {
                $parsedUri = $null
                if (-not [Uri]::TryCreate([string]$Instance,[UriKind]::Absolute,[ref]$parsedUri)) { $null = $Errors.Add("$($Path): value is not an absolute URI.") }
            } else { $null = $Errors.Add("$($Path): unsupported format '$format' (fail-closed).") }
        }
    }
    if (($kind -eq 'integer') -or ($kind -eq 'number')) {
        $numeric = [double]$Instance
        if ((Test-EcoHasProperty $SchemaNode 'minimum') -and $numeric -lt [double](Get-EcoProperty $SchemaNode 'minimum')) { $null = $Errors.Add("$($Path): number is below minimum.") }
        if ((Test-EcoHasProperty $SchemaNode 'maximum') -and $numeric -gt [double](Get-EcoProperty $SchemaNode 'maximum')) { $null = $Errors.Add("$($Path): number exceeds maximum.") }
    }
    if ($kind -eq 'array') {
        $count = @($Instance).Count
        if ((Test-EcoHasProperty $SchemaNode 'minItems') -and $count -lt [int](Get-EcoProperty $SchemaNode 'minItems')) { $null = $Errors.Add("$($Path): array has fewer than minItems.") }
        if ((Test-EcoHasProperty $SchemaNode 'maxItems') -and $count -gt [int](Get-EcoProperty $SchemaNode 'maxItems')) { $null = $Errors.Add("$($Path): array exceeds maxItems.") }
        if ((Get-EcoProperty $SchemaNode 'uniqueItems' $false) -eq $true) {
            $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
            for ($i = 0; $i -lt $count; $i++) {
                $key = ConvertTo-EcosystemCanonicalJson $Instance[$i]
                if (-not $seen.Add($key)) { $null = $Errors.Add("$($Path)[$i]: duplicate array item violates uniqueItems.") }
            }
        }
        if (Test-EcoHasProperty $SchemaNode 'items') {
            for ($i = 0; $i -lt $count; $i++) { Test-EcoJsonSchemaNode $Instance[$i] (Get-EcoProperty $SchemaNode 'items') $RootSchema "$Path[$i]" $Errors }
        }
    }
    if ($kind -eq 'object') {
        if (Test-EcoHasProperty $SchemaNode 'required') {
            foreach ($requiredName in (Get-EcoProperty $SchemaNode 'required')) {
                if (-not (Test-EcoHasProperty $Instance ([string]$requiredName))) { $null = $Errors.Add("$($Path): missing required property '$requiredName'.") }
            }
        }
        $properties = Get-EcoProperty $SchemaNode 'properties'
        $known = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        foreach ($name in (Get-EcoPropertyNames $properties)) {
            $null = $known.Add([string]$name)
            if (Test-EcoHasProperty $Instance $name) {
                $propertyValue = $null
                if ($Instance -is [System.Collections.IDictionary]) {
                    foreach ($key in $Instance.Keys) {
                        if ([string]$key -ceq $name) { $propertyValue = $Instance[$key]; break }
                    }
                } else {
                    foreach ($property in $Instance.PSObject.Properties) {
                        if ([string]$property.Name -ceq $name) { $propertyValue = $property.Value; break }
                    }
                }
                $propertySchema = Get-EcoProperty $properties $name
                Test-EcoJsonSchemaNode -Instance $propertyValue -SchemaNode $propertySchema -RootSchema $RootSchema -Path "$Path/$name" -Errors $Errors
            }
        }
        if (Test-EcoHasProperty $SchemaNode 'additionalProperties') {
            $additional = Get-EcoProperty $SchemaNode 'additionalProperties'
            foreach ($name in (Get-EcoPropertyNames $Instance)) {
                if (-not $known.Contains([string]$name)) {
                    if ($additional -is [bool]) {
                        if (-not $additional) { $null = $Errors.Add("$($Path): unknown property '$name' is forbidden.") }
                    } else { Test-EcoJsonSchemaNode (Get-EcoProperty $Instance $name) $additional $RootSchema "$Path/$name" $Errors }
                }
            }
        }
    }
    if (Test-EcoHasProperty $SchemaNode 'allOf') {
        foreach ($subSchema in (Get-EcoProperty $SchemaNode 'allOf')) { Test-EcoJsonSchemaNode $Instance $subSchema $RootSchema $Path $Errors }
    }
    if (Test-EcoHasProperty $SchemaNode 'if') {
        $probe = New-Object System.Collections.ArrayList
        Test-EcoJsonSchemaNode $Instance (Get-EcoProperty $SchemaNode 'if') $RootSchema $Path $probe
        if ($probe.Count -eq 0 -and (Test-EcoHasProperty $SchemaNode 'then')) { Test-EcoJsonSchemaNode $Instance (Get-EcoProperty $SchemaNode 'then') $RootSchema $Path $Errors }
    }
}
function Test-EcosystemJsonSchema {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][AllowNull()][object]$Instance,[Parameter(Mandatory=$true)][object]$Schema)
    $errors = New-Object System.Collections.ArrayList
    Test-EcoSchemaVocabularyNode $Schema '#' $errors
    if ($errors.Count -eq 0) { Test-EcoJsonSchemaNode $Instance $Schema $Schema '$' $errors }
    return [pscustomobject][ordered]@{ valid=($errors.Count -eq 0); errors=@($errors.ToArray()); validator='SHARNOU_OWNED_JSON_SCHEMA_2020_12_SUBSET_FAIL_CLOSED' }
}
function Get-EcoCampaignNodes {
    param([object]$Campaign)
    $nodes = New-Object System.Collections.ArrayList
    foreach ($milestone in (Get-EcoProperty $Campaign 'milestones' @())) {
        $null = $nodes.Add([pscustomobject]@{ id=[string](Get-EcoProperty $milestone 'id'); title=[string](Get-EcoProperty $milestone 'title'); dependsOn=@(Get-EcoProperty $milestone 'dependsOn' @()); scope='DGA'; source=$milestone })
    }
    foreach ($adapter in (Get-EcoProperty $Campaign 'workloadAdapters' @())) {
        $adapterId = [string](Get-EcoProperty $adapter 'adapterId')
        $sourceManifest = Get-EcoProperty $adapter 'sourceManifestSnapshot'
        if ($adapterId -eq 'gfx-campaign-v1' -and $null -ne $sourceManifest) { $workloadMilestones = @(Get-EcoProperty $sourceManifest 'milestones' @()) }
        else { $workloadMilestones = @(Get-EcoProperty $adapter 'milestones' @()) }
        foreach ($milestone in $workloadMilestones) {
            $null = $nodes.Add([pscustomobject]@{ id=[string](Get-EcoProperty $milestone 'id'); title=[string](Get-EcoProperty $milestone 'title'); dependsOn=@(Get-EcoProperty $milestone 'dependsOn' @()); scope=$adapterId; source=$milestone })
        }
    }
    return ,($nodes.ToArray())
}
function Get-EcosystemTopologicalOrder {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][object[]]$Nodes)
    $errors = New-Object System.Collections.ArrayList
    # JSON string identifiers are case-sensitive. Use ordinal dictionaries and
    # sets rather than PowerShell's default case-insensitive hashtables.
    $ordinal = [System.StringComparer]::Ordinal
    $byId = [System.Collections.Generic.Dictionary[string,object]]::new($ordinal)
    $indegree = [System.Collections.Generic.Dictionary[string,int]]::new($ordinal)
    $outgoing = [System.Collections.Generic.Dictionary[string,object]]::new($ordinal)
    foreach ($node in $Nodes) {
        $id = [string]$node.id
        if ([string]::IsNullOrWhiteSpace($id)) { $null = $errors.Add('Milestone ID is empty.'); continue }
        if ($byId.ContainsKey($id)) { $null = $errors.Add("Duplicate milestone ID '$id'."); continue }
        $byId.Add($id,$node)
        $indegree.Add($id,0)
        $outgoing.Add($id,(New-Object System.Collections.ArrayList))
    }
    foreach ($node in $Nodes) {
        $id = [string]$node.id
        if (-not $byId.ContainsKey($id)) { continue }
        $seenDependencies = [System.Collections.Generic.HashSet[string]]::new($ordinal)
        foreach ($dependencyValue in @($node.dependsOn)) {
            $dependency = [string]$dependencyValue
            if (-not $seenDependencies.Add($dependency)) { $null = $errors.Add("Milestone '$id' declares duplicate dependency '$dependency'."); continue }
            if ($dependency -ceq $id) { $null = $errors.Add("Milestone '$id' depends on itself."); continue }
            if (-not $byId.ContainsKey($dependency)) { $null = $errors.Add("Milestone '$id' has dangling dependency '$dependency'."); continue }
            $indegree[$id] = [int]$indegree[$id] + 1
            $null = $outgoing[$dependency].Add($id)
        }
    }
    if ($errors.Count -gt 0) { return [pscustomobject][ordered]@{ valid=$false; topologicalOrder=@(); errors=@($errors.ToArray()); nodeCount=$byId.Count } }
    $ready = New-Object System.Collections.ArrayList; $ordered = New-Object System.Collections.ArrayList
    foreach ($id in $indegree.Keys) { if ($indegree[$id] -eq 0) { $null = $ready.Add([string]$id) } }
    while ($ready.Count -gt 0) {
        $readyArray = [string[]]$ready.ToArray()
        [Array]::Sort($readyArray,$ordinal)
        $next = $readyArray[0]; [void]$ready.Remove($next); $null = $ordered.Add($next)
        $dependents = [string[]]$outgoing[$next].ToArray()
        [Array]::Sort($dependents,$ordinal)
        foreach ($dependent in $dependents) {
            $indegree[$dependent] = [int]$indegree[$dependent] - 1
            if ($indegree[$dependent] -eq 0) { $null = $ready.Add($dependent) }
        }
    }
    if ($ordered.Count -ne $byId.Count) {
        $remaining = [string[]]@($indegree.Keys | Where-Object { $indegree[$_] -gt 0 })
        [Array]::Sort($remaining,$ordinal)
        $null = $errors.Add("Dependency cycle detected among: $($remaining -join ', ').")
    }
    return [pscustomobject][ordered]@{ valid=($errors.Count -eq 0); topologicalOrder=@($ordered.ToArray()); errors=@($errors.ToArray()); nodeCount=$byId.Count }
}
function Get-EcosystemGitBlobSha1 {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][byte[]]$Bytes)
    $header = [System.Text.Encoding]::ASCII.GetBytes(('blob ' + [string]$Bytes.Length + [char]0))
    $buffer = New-Object byte[] ($header.Length + $Bytes.Length)
    [Array]::Copy($header,0,$buffer,0,$header.Length); [Array]::Copy($Bytes,0,$buffer,$header.Length,$Bytes.Length)
    $sha = [System.Security.Cryptography.SHA1]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($buffer)).Replace('-','').ToLowerInvariant()) } finally { $sha.Dispose() }
}
function Test-EcosystemGfxAdapter {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][object]$Adapter)
    $errors = New-Object System.Collections.ArrayList
    $sourceValidation = $null
    $expectedIds = @('GFX-0.1','GFX-0.2','GFX-0.3','GFX-0.4','GFX-0.5','GFX-0.6','GFX-A.1','GFX-A.2','GFX-A.3','GFX-0.7','GFX-0.8')
    $manifest = Get-EcoProperty $Adapter 'sourceManifestSnapshot'; $schema = Get-EcoProperty $Adapter 'sourceSchemaSnapshot'
    if ($null -eq $manifest -or $null -eq $schema) { $null = $errors.Add('GFX adapter must embed both pinned source manifest and source schema snapshots.') }
    else {
        $actualIds = @((Get-EcoProperty $manifest 'milestones' @()) | ForEach-Object { [string](Get-EcoProperty $_ 'id') })
        if (($actualIds -join '|') -cne ($expectedIds -join '|')) { $null = $errors.Add('GFX adapter does not preserve the exact eleven source milestone IDs and order.') }
        if ((@(Get-EcoProperty $Adapter 'sourceMilestoneIds' @()) -join '|') -cne ($expectedIds -join '|')) { $null = $errors.Add('GFX adapter sourceMilestoneIds do not match the pinned source manifest.') }
        foreach ($name in @('schemaVersion','campaignId','repository','defaultBranch','requestedMode','activation','executionPolicy','generationRequirements','milestones','globalAcceptance','continuousImprovement')) {
            if (-not (Test-EcoHasProperty $manifest $name)) { $null = $errors.Add("GFX source snapshot is missing '$name'.") }
        }
        foreach ($milestone in (Get-EcoProperty $manifest 'milestones' @())) {
            foreach ($name in @('id','dependsOn','allowedPaths','acceptanceGates','hardStops','requiresRealWindowsRuntimeEvidence','requiresPhysicalGpuEvidence','requiredOwnerDecisions')) {
                if (-not (Test-EcoHasProperty $milestone $name)) { $null = $errors.Add("GFX milestone '$(Get-EcoProperty $milestone 'id')' lost required gate field '$name'.") }
            }
            $milestonePaths = @(Get-EcoProperty $milestone 'allowedPaths' @())
            if ($milestonePaths.Count -eq 0) { $null = $errors.Add("GFX milestone '$(Get-EcoProperty $milestone 'id')' has no preserved allowed-path list.") }
            foreach ($allowedPath in $milestonePaths) {
                $pathText = [string]$allowedPath
                if ($pathText -cnotmatch '^(?!/)(?!.*\.\.)(?!.*:)[A-Za-z0-9._*/-]+\z') {
                    $null = $errors.Add("GFX milestone '$(Get-EcoProperty $milestone 'id')' contains an unsafe allowed path '$pathText'.")
                }
            }
        }
        if ((ConvertTo-EcosystemCanonicalJson (Get-EcoProperty $manifest 'continuousImprovement')) -cne (ConvertTo-EcosystemCanonicalJson (Get-EcoProperty $Adapter 'sourceContinuousImprovementPolicy'))) {
            $null = $errors.Add('GFX continuous-improvement policy differs from the pinned source snapshot.')
        }
        foreach ($flag in @('preserveSourceDependencies','preserveAllowedPaths','preservePhysicalGpuGates','preserveOwnerDecisionGates','preserveHardStops')) {
            if ((Get-EcoProperty $Adapter $flag) -ne $true) { $null = $errors.Add("GFX adapter must preserve $flag.") }
        }
        if ((Get-EcoProperty $Adapter 'sourceGitBlobSha') -cne '0797f2923ef2daf51d2ee6339111ab2ece7bf381') { $null = $errors.Add('GFX source manifest blob pin mismatch.') }
        if ((Get-EcoProperty $Adapter 'sourceSchemaGitBlobSha') -cne 'fd2bf0dfd47383dde6751ca4dfa35131e28331fa') { $null = $errors.Add('GFX source schema blob pin mismatch.') }
        if ((Get-EcoProperty $Adapter 'sourceHeadSha') -cne '9db82798bd3e4f97f16cbfa74baee85687932ce1') { $null = $errors.Add('GFX source head pin mismatch.') }
        $roundTrip = ConvertFrom-Json -InputObject (ConvertTo-EcosystemCanonicalJson $manifest) -AsHashtable -DateKind String -ErrorAction Stop
        if ((ConvertTo-EcosystemCanonicalJson $roundTrip) -cne (ConvertTo-EcosystemCanonicalJson $manifest)) { $null = $errors.Add('GFX source manifest canonical round-trip identity failed.') }
        $roundTripSchema = ConvertFrom-Json -InputObject (ConvertTo-EcosystemCanonicalJson $schema) -AsHashtable -DateKind String -ErrorAction Stop
        if ((ConvertTo-EcosystemCanonicalJson $roundTripSchema) -cne (ConvertTo-EcosystemCanonicalJson $schema)) { $null = $errors.Add('GFX source schema canonical round-trip identity failed.') }
        $sourceValidation = Test-EcosystemJsonSchema -Instance $manifest -Schema $schema
        foreach ($sourceError in $sourceValidation.errors) { $null = $errors.Add("GFX source manifest/schema validation: $sourceError") }
    }
    return [pscustomobject][ordered]@{
        valid=($errors.Count -eq 0); errors=@($errors.ToArray()); milestoneIds=@($expectedIds); milestoneCount=$expectedIds.Count
        qualification='STRUCTURAL_SNAPSHOT_AND_CANONICAL_ROUND_TRIP_ONLY'; sourceManifestSchemaValid=($null -ne $sourceValidation -and $sourceValidation.valid); liveSourceReFetch='NOT_RUN'; sourceSchemaStandardsExecution='NOT_RUN'
    }
}
function Get-EcoVerifiedApiSnapshot {
    param(
        [AllowNull()][object]$Snapshot,
        [string]$ExpectedRepository,
        [long]$ExpectedNumber,
        [ValidateSet('pull_request','workflow_run')][string]$SnapshotKind
    )
    $errors = New-Object System.Collections.ArrayList
    if ($null -eq $Snapshot) {
        $null = $errors.Add('Required independent API response snapshot is absent.')
        return [pscustomobject][ordered]@{ valid=$false; errors=@($errors.ToArray()); payload=$null; responseSha256='' }
    }

    $expectedSchema = 'sharnou.devagent.github-api-snapshot/1'
    $expectedSource = if ($SnapshotKind -eq 'pull_request') { 'GITHUB_PULL_REQUEST_API_SNAPSHOT' } else { 'GITHUB_ACTIONS_RUN_API_SNAPSHOT' }
    $expectedPath = if ($SnapshotKind -eq 'pull_request') { "pulls/$ExpectedNumber" } else { "actions/runs/$ExpectedNumber" }
    $expectedUrl = "https://api.github.com/repos/$ExpectedRepository/$expectedPath"

    if ((Get-EcoProperty $Snapshot 'schemaVersion') -cne $expectedSchema) { $null = $errors.Add('Unsupported API snapshot schema version.') }
    if ((Get-EcoProperty $Snapshot 'snapshotKind') -cne $SnapshotKind) { $null = $errors.Add('API snapshot kind mismatch.') }
    if ((Get-EcoProperty $Snapshot 'source') -cne $expectedSource) { $null = $errors.Add('API snapshot source type mismatch.') }
    if ((Get-EcoProperty $Snapshot 'repository') -cne $ExpectedRepository) { $null = $errors.Add('API snapshot repository mismatch.') }
    if ([long](Get-EcoProperty $Snapshot 'number' 0) -ne $ExpectedNumber) { $null = $errors.Add('API snapshot resource number mismatch.') }
    if ((Get-EcoProperty $Snapshot 'sourceUrl') -cne $expectedUrl) { $null = $errors.Add('API snapshot URL does not match the expected repository/resource endpoint.') }
    if ((Get-EcoProperty $Snapshot 'httpMethod') -cne 'GET') { $null = $errors.Add('API snapshot HTTP method must be GET; mutation methods are not accepted.') }
    if ([int](Get-EcoProperty $Snapshot 'responseStatus' 0) -ne 200) { $null = $errors.Add('API snapshot HTTP response status must be 200.') }

    $capturedAt = [string](Get-EcoProperty $Snapshot 'capturedAtUtc' '')
    $capturedTime = [DateTimeOffset]::MinValue
    if (-not [DateTimeOffset]::TryParse($capturedAt,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::AssumeUniversal,[ref]$capturedTime)) {
        $null = $errors.Add('API snapshot capture timestamp is missing or invalid.')
    }

    $responseBody = [string](Get-EcoProperty $Snapshot 'responseBody' '')
    if ([string]::IsNullOrWhiteSpace($responseBody)) {
        $null = $errors.Add('API snapshot response body is empty.')
        return [pscustomobject][ordered]@{ valid=$false; errors=@($errors.ToArray()); payload=$null; responseSha256='' }
    }
    if ($responseBody.Length -gt 1048576) { $null = $errors.Add('API snapshot response body exceeds the one-megabyte bound.') }

    $responseSha256 = ''
    try {
        $utf8 = New-Object System.Text.UTF8Encoding($false,$true)
        $responseBytes = $utf8.GetBytes($responseBody)
        if ($responseBytes.Length -gt 1048576) { $null = $errors.Add('API snapshot response body exceeds the one-megabyte UTF-8 byte bound.') }
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try { $responseSha256 = ([BitConverter]::ToString($sha.ComputeHash($responseBytes))).Replace('-','').ToLowerInvariant() }
        finally { $sha.Dispose() }
    } catch {
        $null = $errors.Add("API snapshot response body could not be hashed as strict UTF-8: $($_.Exception.Message)")
    }

    $declaredSha256 = [string](Get-EcoProperty $Snapshot 'responseSha256' '')
    if ($declaredSha256 -notmatch '^[0-9a-f]{64}$' -or $declaredSha256 -cne $responseSha256) {
        $null = $errors.Add('API snapshot response SHA-256 is missing, malformed, or differs from the response-body bytes.')
    }

    $payload = $null
    try { $payload = ConvertFrom-Json -InputObject $responseBody -AsHashtable -DateKind String -ErrorAction Stop }
    catch { $null = $errors.Add("API snapshot response body is not valid JSON: $($_.Exception.Message)") }

    if ($null -ne $payload) {
        if ($SnapshotKind -eq 'pull_request') {
            if ([long](Get-EcoProperty $payload 'number' 0) -ne $ExpectedNumber) {
                $null = $errors.Add('Pull-request API payload number does not match its snapshot key.')
            }
            $baseRepository = Get-EcoProperty (Get-EcoProperty $payload 'base') 'repo'
            $headRepository = Get-EcoProperty (Get-EcoProperty $payload 'head') 'repo'
            if ((Get-EcoProperty $baseRepository 'full_name') -cne $ExpectedRepository) {
                $null = $errors.Add('Pull-request API base repository identity does not match the expected repository.')
            }
            $headRepositoryName = [string](Get-EcoProperty $headRepository 'full_name' '')
            if ($headRepositoryName -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') {
                $null = $errors.Add('Pull-request API head repository identity is missing or malformed.')
            }
        } else {
            if ([long](Get-EcoProperty $payload 'id' 0) -ne $ExpectedNumber) {
                $null = $errors.Add('Workflow-run API payload ID does not match its snapshot key.')
            }
            $repositoryName = [string](Get-EcoProperty (Get-EcoProperty $payload 'repository') 'full_name' '')
            if ($repositoryName -cne $ExpectedRepository) {
                $null = $errors.Add('Workflow-run API repository identity does not match the expected repository.')
            }
        }
    }
    return [pscustomobject][ordered]@{
        valid=($errors.Count -eq 0)
        errors=@($errors.ToArray())
        payload=$payload
        responseSha256=$responseSha256
        capturedAtUtc=$capturedAt
        sourceUrl=$expectedUrl
    }
}

function Test-EcosystemEvidenceObject {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object]$Evidence,
        [Parameter(Mandatory=$true)][string]$ExpectedRepository,
        [Parameter(Mandatory=$true)][int]$ExpectedNumber,
        [AllowNull()][object]$ReferenceSnapshot=$null,
        [AllowNull()][object]$WorkflowSnapshot=$null,
        [string[]]$RequiredArtifacts=@(),
        [string]$ExpectedHeadSha='',
        [bool]$RequireIndependentReview=$true,
        [bool]$RequireOwnerAcceptance=$true
    )
    $errors = New-Object System.Collections.ArrayList
    $stale = $false
    $workflowState = 'INCONCLUSIVE'
    $workflowCheck = $null

    if ((Get-EcoProperty $Evidence 'schemaVersion') -cne 'sharnou.devagent.ecosystem-pr-evidence/1') { $null = $errors.Add('Unsupported evidence schema version.') }
    if ((Get-EcoProperty $Evidence 'repository') -cne $ExpectedRepository) { $null = $errors.Add('Evidence repository identity mismatch.') }
    if ([int](Get-EcoProperty $Evidence 'number' 0) -ne $ExpectedNumber) { $null = $errors.Add('Evidence PR number mismatch.') }

    $referenceCheck = Get-EcoVerifiedApiSnapshot -Snapshot $ReferenceSnapshot -ExpectedRepository $ExpectedRepository -ExpectedNumber $ExpectedNumber -SnapshotKind 'pull_request'
    foreach ($message in $referenceCheck.errors) { $null = $errors.Add("PR reference snapshot: $message") }
    $referencePayload = $referenceCheck.payload
    $referenceHeadSha = ''
    $referenceBaseSha = ''
    $referenceHeadBranch = ''
    $referenceBaseBranch = ''
    $referenceState = ''
    $referenceDraft = $false
    $referenceMerged = $false

    if ($null -ne $referencePayload) {
        $referenceBase = Get-EcoProperty $referencePayload 'base'
        $referenceHead = Get-EcoProperty $referencePayload 'head'
        $referenceHeadSha = [string](Get-EcoProperty $referenceHead 'sha' '')
        $referenceBaseSha = [string](Get-EcoProperty $referenceBase 'sha' '')
        $referenceHeadBranch = [string](Get-EcoProperty $referenceHead 'ref' '')
        $referenceBaseBranch = [string](Get-EcoProperty $referenceBase 'ref' '')
        $referenceState = [string](Get-EcoProperty $referencePayload 'state' '')
        $referenceDraft = [bool](Get-EcoProperty $referencePayload 'draft' $false)
        $referenceMerged = [bool](Get-EcoProperty $referencePayload 'merged' $false)
    }

    if ((Get-EcoProperty $Evidence 'state') -cne $referenceState -or (Get-EcoProperty $Evidence 'draft') -ne $referenceDraft -or (Get-EcoProperty $Evidence 'merged') -ne $referenceMerged) {
        $null = $errors.Add('Evidence open/draft/merged state differs from the independently supplied PR API response.')
    }
    if ((Get-EcoProperty $Evidence 'baseBranch') -cne $referenceBaseBranch) { $null = $errors.Add('Evidence PR base branch differs from the PR API response.') }
    if ((Get-EcoProperty $Evidence 'baseSha') -cne $referenceBaseSha) { $null = $errors.Add('Evidence PR base SHA differs from the PR API response.') }
    if ((Get-EcoProperty $Evidence 'headBranch') -cne $referenceHeadBranch) { $null = $errors.Add('Evidence PR head branch differs from the PR API response.') }

    $headSha = [string](Get-EcoProperty $Evidence 'headSha' '')
    if ($headSha -notmatch '^[0-9a-f]{40}$' -or $referenceHeadSha -notmatch '^[0-9a-f]{40}$') {
        $null = $errors.Add('PR exact head SHA is missing or malformed.')
        $stale = $true
    } elseif ($headSha -cne $referenceHeadSha) {
        $null = $errors.Add('Evidence PR head SHA differs from the independently supplied current PR API response.')
        $stale = $true
    }
    if (-not [string]::IsNullOrWhiteSpace($ExpectedHeadSha) -and $referenceHeadSha -cne $ExpectedHeadSha) {
        $null = $errors.Add('Current PR head SHA differs from the exact head pinned by the workload milestone.')
        $stale = $true
    }
    foreach ($field in @('commitSha','testedHeadSha')) {
        $value = [string](Get-EcoProperty $Evidence $field '')
        if ($value -notmatch '^[0-9a-f]{40}$') {
            $null = $errors.Add("$field is missing or malformed.")
            $stale = $true
        } elseif ($value -cne $referenceHeadSha) {
            $null = $errors.Add("$field does not match the independently supplied PR API head.")
            $stale = $true
        }
    }

    $runId = [long](Get-EcoProperty $Evidence 'workflowRunId' 0)
    if ($runId -le 0) {
        $workflowState = 'NOT_RUN'
        $null = $errors.Add('Exact-head workflow run has not been captured.')
    } elseif ($null -eq $WorkflowSnapshot) {
        $workflowState = 'INCONCLUSIVE'
        $null = $errors.Add('Workflow-run API response snapshot is missing; status and head association are unverified.')
    } else {
        $workflowCheck = Get-EcoVerifiedApiSnapshot -Snapshot $WorkflowSnapshot -ExpectedRepository $ExpectedRepository -ExpectedNumber ([long]$runId) -SnapshotKind 'workflow_run'
        foreach ($message in $workflowCheck.errors) { $null = $errors.Add("Workflow-run snapshot: $message") }
        $workflowPayload = $workflowCheck.payload
        if ($null -eq $workflowPayload) {
            $workflowState = 'INCONCLUSIVE'
        } else {
            $runHeadSha = [string](Get-EcoProperty $workflowPayload 'head_sha' '')
            $runHeadBranch = [string](Get-EcoProperty $workflowPayload 'head_branch' '')
            $runStatus = ([string](Get-EcoProperty $workflowPayload 'status' '')).ToLowerInvariant()
            $runConclusion = ([string](Get-EcoProperty $workflowPayload 'conclusion' '')).ToLowerInvariant()
            $prHeadObject = Get-EcoProperty $referencePayload 'head'
            $prHeadRepository = Get-EcoProperty $prHeadObject 'repo'
            $workflowHeadRepository = Get-EcoProperty $workflowPayload 'head_repository'
            $prHeadRepositoryName = [string](Get-EcoProperty $prHeadRepository 'full_name' '')
            $workflowHeadRepositoryName = [string](Get-EcoProperty $workflowHeadRepository 'full_name' '')
            if ([string]::IsNullOrWhiteSpace($workflowHeadRepositoryName) -or $workflowHeadRepositoryName -cne $prHeadRepositoryName) {
                $workflowState = 'BLOCKED'
                $null = $errors.Add('Workflow-run head repository differs from the PR head repository.')
            } elseif ($runHeadBranch -cne $referenceHeadBranch) {
                $workflowState = 'BLOCKED'
                $null = $errors.Add('Workflow-run head branch differs from the PR source branch.')
            } elseif ($runHeadSha -cne $referenceHeadSha) {
                $workflowState = 'STALE'
                $stale = $true
                $null = $errors.Add('Workflow-run head SHA differs from the independently supplied PR head SHA.')
            } elseif (@('queued','requested','waiting','in_progress','pending') -contains $runStatus) {
                $workflowState = 'IN_PROGRESS'
                $null = $errors.Add('Exact-head workflow is still running and cannot qualify.')
            } elseif ($runStatus -eq 'completed' -and $runConclusion -eq 'success') {
                $workflowState = 'SUCCESS'
            } elseif ($runStatus -eq 'completed' -and @('failure','cancelled','timed_out','action_required','startup_failure','stale') -contains $runConclusion) {
                $workflowState = 'BLOCKED'
                $null = $errors.Add('Exact-head workflow completed without success.')
            } else {
                $workflowState = 'INCONCLUSIVE'
                $null = $errors.Add('Workflow status/conclusion is missing or not a recognized completed result.')
            }
        }
    }

    $totals = Get-EcoProperty $Evidence 'testTotals'
    $passed = [int](Get-EcoProperty $totals 'passed' -1)
    $failed = [int](Get-EcoProperty $totals 'failed' -1)
    $skipped = [int](Get-EcoProperty $totals 'skipped' -1)
    $total = [int](Get-EcoProperty $totals 'total' -1)
    if ($passed -le 0 -or $failed -ne 0 -or $skipped -ne 0 -or $total -ne ($passed + $failed + $skipped)) {
        $null = $errors.Add('Test totals are missing, inconsistent, failed, or include skipped assertions.')
    }

    $artifacts = @(Get-EcoProperty $Evidence 'artifacts' @())
    foreach ($requiredName in $RequiredArtifacts) {
        $matches = @($artifacts | Where-Object { (Get-EcoProperty $_ 'name') -ceq $requiredName })
        if ($matches.Count -eq 0) { $null = $errors.Add("Required artifact '$requiredName' is missing."); continue }
        $artifact = $matches[0]
        if ((Get-EcoProperty $artifact 'downloadState') -cne 'DOWNLOADED') { $null = $errors.Add("Required artifact '$requiredName' was not downloaded.") }
        $digest = [string](Get-EcoProperty $artifact 'sha256' '')
        $verified = [string](Get-EcoProperty $artifact 'verifiedSha256' '')
        if ($digest -notmatch '^[0-9a-f]{64}$' -or $verified -notmatch '^[0-9a-f]{64}$' -or $digest -cne $verified) {
            $null = $errors.Add("Required artifact '$requiredName' has a missing, malformed, or mismatched SHA-256 digest.")
        }
    }

    if ($RequireIndependentReview) {
        $review = Get-EcoProperty $Evidence 'independentReview'
        if ((Get-EcoProperty $review 'status') -cne 'PASS' -or (Get-EcoProperty $review 'reviewedHeadSha') -cne $referenceHeadSha) {
            $null = $errors.Add('Independent review is absent, non-passing, or bound to another exact PR head.')
        }
        $reviewDigest = [string](Get-EcoProperty $review 'reportSha256' '')
        $verifiedReviewDigest = [string](Get-EcoProperty $review 'verifiedReportSha256' '')
        if ($reviewDigest -notmatch '^[0-9a-f]{64}$' -or $verifiedReviewDigest -cne $reviewDigest) {
            $null = $errors.Add('Independent review report digest is missing or mismatched.')
        }
    }

    $ownerAcceptancePending = $false
    if ($RequireOwnerAcceptance) {
        $acceptance = Get-EcoProperty $Evidence 'ownerAcceptance'
        if ((Get-EcoProperty $acceptance 'status') -cne 'RECORDED' -or (Get-EcoProperty $acceptance 'acceptedHeadSha') -cne $referenceHeadSha) {
            $ownerAcceptancePending = $true
        } else {
            $sourceUrl = [string](Get-EcoProperty $acceptance 'sourceRecordUrl' '')
            $parsedUrl = $null
            if (-not [Uri]::TryCreate($sourceUrl,[UriKind]::Absolute,[ref]$parsedUrl) -or $parsedUrl.Scheme -cne 'https' -or $parsedUrl.Host -cne 'github.com') {
                $null = $errors.Add('Recorded owner acceptance must reference an HTTPS GitHub record.')
            }
        }
    }

    $status = 'ACCEPTED'
    if (-not $referenceCheck.valid) { $status = 'BLOCKED' }
    elseif ($stale) { $status = 'STALE' }
    elseif (@('NOT_RUN','IN_PROGRESS','INCONCLUSIVE','BLOCKED') -contains $workflowState) { $status = $workflowState }
    elseif ($errors.Count -gt 0) { $status = 'BLOCKED' }
    else {
        # DGA-0.2 validates supplied PR/workflow snapshots, but it does not fetch or
        # verify GitHub review records or owner-acceptance comments. Never promote
        # a self-reported review/acceptance envelope to ACCEPTED at this layer.
        $status = 'OWNER_REVIEW'
    }

    return [pscustomobject][ordered]@{
        valid=($errors.Count -eq 0)
        status=$status
        qualificationBoundary='REVIEW_AND_OWNER_API_PROVENANCE_PENDING'
        errors=@($errors.ToArray())
        repository=$ExpectedRepository
        number=$ExpectedNumber
        exactHeadSha=$referenceHeadSha
        workflowRunId=$runId
        workflowState=$workflowState
        referenceSnapshotSha256=$referenceCheck.responseSha256
        workflowSnapshotSha256=$(if ($null -ne $WorkflowSnapshot -and $null -ne $workflowCheck) { $workflowCheck.responseSha256 } else { '' })
        passed=$passed
        failed=$failed
        skipped=$skipped
        artifactCount=$artifacts.Count
        independentReviewRequired=$RequireIndependentReview
        ownerAcceptanceRequired=$RequireOwnerAcceptance
        ownerAcceptancePending=$ownerAcceptancePending
        sourceRetrievalPerformed='NO_NETWORK_READS_IN_DGA_0_2'
    }
}
function Test-EcosystemCampaignObject {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][object]$Campaign,[Parameter(Mandatory=$true)][object]$Schema)
    $schemaResult = Test-EcosystemJsonSchema -Instance $Campaign -Schema $Schema
    $errors = New-Object System.Collections.ArrayList
    foreach ($message in $schemaResult.errors) { $null = $errors.Add([string]$message) }
    $repositories = @((Get-EcoProperty $Campaign 'repositoryPins' @()) | ForEach-Object { [string](Get-EcoProperty $_ 'repository') })
    if ($repositories.Count -ne 4 -or @($repositories | Select-Object -Unique).Count -ne 4) { $null = $errors.Add('Exactly four unique repository pins are required.') }
    foreach ($repository in @('Sharnou/Sharnou-Compiler','Sharnou/Sharnou-IDE','Sharnou/Sharnou-Engine','Sharnou/Honour-War')) {
        if ($repositories -cnotcontains $repository) { $null = $errors.Add("Missing repository pin: $repository.") }
    }
    $policy = Get-EcoProperty $Campaign 'executionPolicy'
    foreach ($pair in @(@('directDefaultBranchWrites',$false),@('arbitraryCommands',$false),@('automaticMerge',$false),@('automaticRelease',$false),@('downloadedExecutableExecution',$false),@('credentialsInPromptsOrModelContext',$false),@('signupRequired',$false),@('failClosedOnUnknownSchemaOrCapability',$true))) {
        if ((Get-EcoProperty $policy $pair[0]) -ne $pair[1]) { $null = $errors.Add("Execution policy invariant failed: $($pair[0]).") }
    }
    foreach ($name in @('modelFacingProcessExecution','autonomousGitHubWrites')) { if ((Get-EcoProperty $policy $name) -cne 'DISABLED') { $null = $errors.Add("$name must remain DISABLED.") } }
    $adapterIds = @((Get-EcoProperty $Campaign 'workloadAdapters' @()) | ForEach-Object { [string](Get-EcoProperty $_ 'adapterId') })
    foreach ($requiredAdapter in @('gfx-campaign-v1','pixel-art-engine-v1','hybrid-25d-engine-v1','sharnou-engine-ide-honourwar-v1')) {
        if ($adapterIds -cnotcontains $requiredAdapter) { $null = $errors.Add("Required workload adapter is missing: $requiredAdapter.") }
    }
    $gfx = @((Get-EcoProperty $Campaign 'workloadAdapters' @()) | Where-Object { (Get-EcoProperty $_ 'adapterId') -ceq 'gfx-campaign-v1' }) | Select-Object -First 1
    if ($null -ne $gfx) { $gfxResult = Test-EcosystemGfxAdapter -Adapter $gfx; foreach ($message in $gfxResult.errors) { $null = $errors.Add("GFX adapter: $message") } }
    $pixel = @((Get-EcoProperty $Campaign 'workloadAdapters' @()) | Where-Object { (Get-EcoProperty $_ 'adapterId') -ceq 'pixel-art-engine-v1' }) | Select-Object -First 1
    $pixelIds = @((Get-EcoProperty $pixel 'milestones' @()) | ForEach-Object { [string](Get-EcoProperty $_ 'id') })
    if (($pixelIds -join '|') -cne 'PA-0.1|PA-0.2|PA-0.3|PA-0.4|PA-0.5|PA-0.6') { $null = $errors.Add('Pixel Art adapter must preserve PA-0.1 through PA-0.6 as a separate track.') }
    $hybrid = @((Get-EcoProperty $Campaign 'workloadAdapters' @()) | Where-Object { (Get-EcoProperty $_ 'adapterId') -ceq 'hybrid-25d-engine-v1' }) | Select-Object -First 1
    $hybridIds = @((Get-EcoProperty $hybrid 'milestones' @()) | ForEach-Object { [string](Get-EcoProperty $_ 'id') })
    if (($hybridIds -join '|') -cne 'H25-0.1|H25-0.2|H25-0.3|H25-0.4|H25-0.5|H25-0.6') { $null = $errors.Add('Hybrid 2.5D adapter must preserve H25-0.1 through H25-0.6 as a separate track.') }
    $nodes = Get-EcoCampaignNodes $Campaign
    $dag = Get-EcosystemTopologicalOrder -Nodes $nodes
    foreach ($message in $dag.errors) { $null = $errors.Add([string]$message) }
    return [pscustomobject][ordered]@{
        valid=($errors.Count -eq 0); errors=@($errors.ToArray()); milestoneCount=$nodes.Count
        dgaMilestoneCount=@((Get-EcoProperty $Campaign 'milestones' @())).Count
        workloadMilestoneCount=$nodes.Count - @((Get-EcoProperty $Campaign 'milestones' @())).Count
        topologicalOrder=@($dag.topologicalOrder); schemaValidator=$schemaResult.validator
        gfxAdapter=$(if ($null -ne $gfx) { $gfxResult } else { $null })
    }
}
function Get-EcosystemCampaignPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object]$Campaign,
        [Parameter(Mandatory=$true)][object]$Validation,
        [object[]]$EvidenceRecords=@(),
        [object[]]$ReferenceSnapshots=@(),
        [object[]]$WorkflowSnapshots=@()
    )
    if (-not $Validation.valid) { throw 'Cannot plan an invalid ecosystem campaign.' }
    # Reject ambiguous records before any readiness calculation.
    $evidenceKeys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($record in $EvidenceRecords) {
        $key = ([string](Get-EcoProperty $record 'repository')) + '|' + [string](Get-EcoProperty $record 'number')
        if (-not $evidenceKeys.Add($key)) { throw "Duplicate evidence record for $key." }
    }
    $referenceKeys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($snapshot in $ReferenceSnapshots) {
        $key = ([string](Get-EcoProperty $snapshot 'repository')) + '|' + [string](Get-EcoProperty $snapshot 'number') + '|' + [string](Get-EcoProperty $snapshot 'snapshotKind')
        if (-not $referenceKeys.Add($key)) { throw "Duplicate PR reference snapshot for $key." }
    }
    $workflowKeys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($snapshot in $WorkflowSnapshots) {
        $key = ([string](Get-EcoProperty $snapshot 'repository')) + '|' + [string](Get-EcoProperty $snapshot 'number') + '|' + [string](Get-EcoProperty $snapshot 'snapshotKind')
        if (-not $workflowKeys.Add($key)) { throw "Duplicate workflow snapshot for $key." }
    }

    $nodeResult = Get-EcoCampaignNodes $Campaign
    $nodes = @($nodeResult)
    $ordinal = [System.StringComparer]::Ordinal
    $nodeById = [System.Collections.Generic.Dictionary[string,object]]::new($ordinal)
    foreach ($node in $nodes) { $nodeById.Add([string]$node.id,$node) }
    $accepted = [System.Collections.Generic.Dictionary[string,bool]]::new($ordinal)
    $items = New-Object System.Collections.ArrayList

    $gfxAdapter = @((Get-EcoProperty $Campaign 'workloadAdapters' @()) | Where-Object { (Get-EcoProperty $_ 'adapterId') -ceq 'gfx-campaign-v1' }) | Select-Object -First 1
    $gfxRepository = [string](Get-EcoProperty (Get-EcoProperty $gfxAdapter 'sourceManifestSnapshot') 'repository' '')

    foreach ($id in $Validation.topologicalOrder) {
        if (-not $nodeById.ContainsKey($id)) { continue }
        $node = $nodeById[$id]
        $source = $node.source
        $scope = [string]$node.scope
        $dependenciesAccepted = $true
        foreach ($dep in @($node.dependsOn)) {
            if (-not $accepted.ContainsKey([string]$dep) -or -not $accepted[[string]$dep]) { $dependenciesAccepted = $false }
        }

        $state = 'NOT_RUN'
        $reasons = New-Object System.Collections.ArrayList
        if (-not $dependenciesAccepted) {
            $state = 'DEFERRED'
            $null = $reasons.Add('One or more predecessor milestones lack qualified exact-head acceptance evidence.')
        } else {
            $candidateRecords = New-Object System.Collections.ArrayList
            $referenceOnlyCount = 0
            $expectedHeadSha = ''

            if ($scope -ceq 'DGA') {
                foreach ($record in @(Get-EcoProperty $source 'records' @())) {
                    if ((Get-EcoProperty $record 'kind') -cne 'pull_request') { continue }
                    if (Test-EcoHasProperty $record 'role') { $referenceOnlyCount++; continue }
                    $null = $candidateRecords.Add($record)
                }
            } elseif ($scope -ceq 'gfx-campaign-v1') {
                $gfxPrNumber = [int](Get-EcoProperty $source 'existingPullRequest' 0)
                if ($gfxPrNumber -gt 0) {
                    $null = $candidateRecords.Add([pscustomobject]@{ repository=$gfxRepository; number=$gfxPrNumber })
                    $expectedHeadSha = [string](Get-EcoProperty $source 'sourceHeadSha' '')
                }
            }

            $declaredStatus = [string](Get-EcoProperty $source 'status' '')
            if ($declaredStatus -ceq 'CANDIDATE_SEQUENCE_INCOMPLETE') {
                $state = 'INCONCLUSIVE'
                $null = $reasons.Add('The declared implementation candidate sequence is incomplete; one component PR cannot qualify the whole milestone.')
            } elseif ($candidateRecords.Count -gt 0) {
                $checks = New-Object System.Collections.ArrayList
                $missingEvidence = $false
                foreach ($candidateRecord in $candidateRecords) {
                    $expectedRepository = [string](Get-EcoProperty $candidateRecord 'repository' '')
                    $expectedNumber = [int](Get-EcoProperty $candidateRecord 'number' 0)
                    $evidenceMatches = @($EvidenceRecords | Where-Object {
                        (Get-EcoProperty $_ 'repository') -ceq $expectedRepository -and [int](Get-EcoProperty $_ 'number' 0) -eq $expectedNumber
                    })
                    if ($evidenceMatches.Count -eq 0) {
                        $missingEvidence = $true
                        $null = $reasons.Add("Required candidate PR $expectedRepository#$expectedNumber has no exact-head evidence record.")
                        continue
                    }
                    $candidate = $evidenceMatches[0]
                    $referenceMatches = @($ReferenceSnapshots | Where-Object {
                        (Get-EcoProperty $_ 'repository') -ceq $expectedRepository -and [int](Get-EcoProperty $_ 'number' 0) -eq $expectedNumber -and (Get-EcoProperty $_ 'snapshotKind') -ceq 'pull_request'
                    })
                    $referenceSnapshot = if ($referenceMatches.Count -gt 0) { $referenceMatches[0] } else { $null }
                    $workflowRunId = [long](Get-EcoProperty $candidate 'workflowRunId' 0)
                    $workflowSnapshot = $null
                    if ($workflowRunId -gt 0) {
                        $workflowMatches = @($WorkflowSnapshots | Where-Object {
                            (Get-EcoProperty $_ 'repository') -ceq $expectedRepository -and [long](Get-EcoProperty $_ 'number' 0) -eq $workflowRunId -and (Get-EcoProperty $_ 'snapshotKind') -ceq 'workflow_run'
                        })
                        if ($workflowMatches.Count -gt 0) { $workflowSnapshot = $workflowMatches[0] }
                    }
                    $candidateExpectedHead = if ($scope -ceq 'gfx-campaign-v1') { $expectedHeadSha } else { '' }
                    $check = Test-EcosystemEvidenceObject -Evidence $candidate -ExpectedRepository $expectedRepository -ExpectedNumber $expectedNumber -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot -RequiredArtifacts @((Get-EcoProperty $candidate 'requiredArtifacts' @())) -ExpectedHeadSha $candidateExpectedHead -RequireIndependentReview $true -RequireOwnerAcceptance $true
                    $null = $checks.Add($check)
                    foreach ($message in $check.errors) { $null = $reasons.Add("${expectedRepository}#${expectedNumber}: $message") }
                }
                if (@($checks | Where-Object { $_.status -eq 'BLOCKED' }).Count -gt 0) {
                    $state = 'BLOCKED'
                } elseif (@($checks | Where-Object { $_.status -eq 'STALE' }).Count -gt 0) {
                    $state = 'STALE'
                } elseif (@($checks | Where-Object { $_.status -eq 'IN_PROGRESS' }).Count -gt 0) {
                    $state = 'IN_PROGRESS'
                } elseif ($missingEvidence) {
                    $state = 'NOT_RUN'
                } elseif (@($checks | Where-Object { $_.status -eq 'NOT_RUN' }).Count -gt 0) {
                    $state = 'NOT_RUN'
                } elseif (@($checks | Where-Object { $_.status -eq 'INCONCLUSIVE' }).Count -gt 0) {
                    $state = 'INCONCLUSIVE'
                } elseif (@($checks | Where-Object { $_.status -eq 'OWNER_REVIEW' }).Count -gt 0) {
                    $state = 'OWNER_REVIEW'
                } elseif (@($checks | Where-Object { $_.status -ne 'ACCEPTED' }).Count -eq 0) {
                    $state = 'ACCEPTED'
                } else {
                    $state = 'INCONCLUSIVE'
                    $null = $reasons.Add('Candidate PR evidence set could not be reduced to one recognized qualification state.')
                }
            } elseif ($referenceOnlyCount -gt 0) {
                $state = 'INCONCLUSIVE'
                $null = $reasons.Add('Only specialized or reference-only PR records exist; no universal candidate PR is declared for this milestone.')
            } else {
                $state = 'READY'
                $null = $reasons.Add('Predecessors are evidence-qualified; no implementation candidate is recorded yet.')
            }
        }

        $accepted[$id] = ($state -eq 'ACCEPTED')
        $null = $items.Add([pscustomobject][ordered]@{
            id=[string]$node.id
            title=[string]$node.title
            scope=$scope
            declaredStatus=[string](Get-EcoProperty $source 'status' '')
            state=$state
            dependencies=@($node.dependsOn)
            reasons=@($reasons.ToArray())
        })
    }

    $itemArray = @($items.ToArray())
    return [pscustomobject][ordered]@{
        schemaVersion='sharnou.devagent.ecosystem-plan/1'
        campaignId=[string](Get-EcoProperty $Campaign 'campaignId')
        campaignState='DECLARATIVE_PLANNING_AND_EVIDENCE_VALIDATION'
        topologicalOrder=@($Validation.topologicalOrder)
        readyMilestones=@($itemArray | Where-Object { $_.state -eq 'READY' } | ForEach-Object { $_.id })
        acceptedMilestones=@($itemArray | Where-Object { $_.state -eq 'ACCEPTED' } | ForEach-Object { $_.id })
        deferredMilestones=@($itemArray | Where-Object { $_.state -eq 'DEFERRED' } | ForEach-Object { $_.id })
        dgaMilestones=@($itemArray | Where-Object { $_.scope -ceq 'DGA' })
        workloadMilestones=@($itemArray | Where-Object { $_.scope -cne 'DGA' })
        milestones=$itemArray
        evidenceRecordCount=@($EvidenceRecords).Count
        referenceSnapshotCount=@($ReferenceSnapshots).Count
        workflowSnapshotCount=@($WorkflowSnapshots).Count
        executionState='DISABLED'
    }
}
Export-ModuleMember -Function Test-EcosystemJsonSchema,Test-EcosystemCampaignObject,Test-EcosystemGfxAdapter,Test-EcosystemEvidenceObject,Get-EcoVerifiedApiSnapshot,Get-EcosystemTopologicalOrder,Get-EcosystemCampaignPlan,ConvertTo-EcosystemCanonicalJson,ConvertFrom-EcosystemJsonBytes,Read-EcosystemJsonFile,Get-EcosystemGitBlobSha1
)
    } catch {
        throw "$Label is malformed or non-strict JSON: $($_.Exception.Message)"
    } finally {
        if ($null -ne $document) { $document.Dispose() }
    }
}
function Read-EcosystemJsonFile {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string]$Path,[int]$MaximumBytes=1048576)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Input file not found: $Path" }
    $item = Get-Item -LiteralPath $Path
    if ($item.Length -gt $MaximumBytes) { throw "Input file exceeds the configured byte limit: $Path" }
    $bytes = [System.IO.File]::ReadAllBytes($item.FullName)
    return (ConvertFrom-EcosystemJsonBytes -Bytes $bytes -MaximumBytes $MaximumBytes -Label $item.Name)
}
function Resolve-EcoJsonPointer {
    param([object]$RootSchema,[string]$Reference)
    if ([string]::IsNullOrWhiteSpace($Reference) -or -not $Reference.StartsWith('#/')) { throw "Only local JSON Schema references are supported: $Reference" }
    $current = $RootSchema
    foreach ($rawPart in ($Reference.Substring(2) -split '/')) {
        $part = $rawPart.Replace('~1', '/').Replace('~0', '~')
        if (-not (Test-EcoHasProperty $current $part)) { throw "Unresolved local schema reference: $Reference" }
        $current = Get-EcoProperty $current $part
    }
    return $current
}
function Test-EcoSchemaVocabularyNode {
    param([object]$SchemaNode,[string]$Path,[System.Collections.ArrayList]$Errors)
    if ($null -eq $SchemaNode -or (Get-EcoJsonType $SchemaNode) -ne 'object') { $null = $Errors.Add("$($Path): schema node must be an object."); return }
    foreach ($key in (Get-EcoPropertyNames $SchemaNode)) {
        if ($script:EcoSupportedSchemaKeywords -notcontains $key) { $null = $Errors.Add("$($Path): unsupported JSON Schema keyword '$key' (fail-closed).") }
    }
    if (Test-EcoHasProperty $SchemaNode 'properties') {
        $properties = Get-EcoProperty $SchemaNode 'properties'
        foreach ($name in (Get-EcoPropertyNames $properties)) { Test-EcoSchemaVocabularyNode (Get-EcoProperty $properties $name) "$Path/properties/$name" $Errors }
    }
    if (Test-EcoHasProperty $SchemaNode '$defs') {
        $defs = Get-EcoProperty $SchemaNode '$defs'
        foreach ($name in (Get-EcoPropertyNames $defs)) { Test-EcoSchemaVocabularyNode (Get-EcoProperty $defs $name) ($Path + '/$defs/' + $name) $Errors }
    }
    if ((Test-EcoHasProperty $SchemaNode 'items') -and ((Get-EcoJsonType (Get-EcoProperty $SchemaNode 'items')) -eq 'object')) {
        Test-EcoSchemaVocabularyNode (Get-EcoProperty $SchemaNode 'items') "$Path/items" $Errors
    }
    if ((Test-EcoHasProperty $SchemaNode 'additionalProperties') -and ((Get-EcoJsonType (Get-EcoProperty $SchemaNode 'additionalProperties')) -eq 'object')) {
        Test-EcoSchemaVocabularyNode (Get-EcoProperty $SchemaNode 'additionalProperties') "$Path/additionalProperties" $Errors
    }
    if (Test-EcoHasProperty $SchemaNode 'allOf') {
        if ($SchemaNode -is [System.Collections.IDictionary]) { $items = $SchemaNode['allOf'] }
        else { $items = $SchemaNode.PSObject.Properties['allOf'].Value }
        $index = 0
        foreach ($subSchema in $items) {
            Test-EcoSchemaVocabularyNode $subSchema "$Path/allOf/$index" $Errors
            $index++
        }
    }
    foreach ($key in @('if','then')) {
        if (Test-EcoHasProperty $SchemaNode $key) { Test-EcoSchemaVocabularyNode (Get-EcoProperty $SchemaNode $key) "$Path/$key" $Errors }
    }
}
function Test-EcoTypeMatch {
    param([object]$Value,[string]$ExpectedType)
    $actual = Get-EcoJsonType $Value
    if ($ExpectedType -eq 'number') { return (($actual -eq 'integer') -or ($actual -eq 'number')) }
    if ($ExpectedType -eq 'integer') { return ($actual -eq 'integer') }
    return ($actual -eq $ExpectedType)
}
function Test-EcoJsonSchemaNode {
    param([AllowNull()][object]$Instance,[object]$SchemaNode,[object]$RootSchema,[string]$Path,[System.Collections.ArrayList]$Errors)
    if ($null -eq $SchemaNode -or (Get-EcoJsonType $SchemaNode) -ne 'object') { $null = $Errors.Add("$($Path): invalid schema node."); return }

    if (Test-EcoHasProperty $SchemaNode '$ref') {
        try {
            $target = Resolve-EcoJsonPointer $RootSchema ([string](Get-EcoProperty $SchemaNode '$ref'))
            Test-EcoJsonSchemaNode $Instance $target $RootSchema $Path $Errors
        } catch { $null = $Errors.Add("$($Path): $($_.Exception.Message)") }
    }
    if (Test-EcoHasProperty $SchemaNode 'type') {
        $types = @(Get-EcoProperty $SchemaNode 'type')
        $matches = $false
        foreach ($type in $types) { if (Test-EcoTypeMatch $Instance ([string]$type)) { $matches = $true; break } }
        if (-not $matches) { $null = $Errors.Add("$($Path): expected JSON type [$($types -join ', ')], got $(Get-EcoJsonType $Instance)."); return }
    }
    if (Test-EcoHasProperty $SchemaNode 'const') {
        if ((ConvertTo-EcosystemCanonicalJson (Get-EcoProperty $SchemaNode 'const')) -cne (ConvertTo-EcosystemCanonicalJson $Instance)) { $null = $Errors.Add("$($Path): value does not match const.") }
    }
    if (Test-EcoHasProperty $SchemaNode 'enum') {
        $found = $false
        foreach ($candidate in (Get-EcoProperty $SchemaNode 'enum')) {
            if ((ConvertTo-EcosystemCanonicalJson $candidate) -ceq (ConvertTo-EcosystemCanonicalJson $Instance)) { $found = $true; break }
        }
        if (-not $found) { $null = $Errors.Add("$($Path): value is not in the allowed enum.") }
    }

    $kind = Get-EcoJsonType $Instance
    if ($kind -eq 'string') {
        $length = ([string]$Instance).Length
        if ((Test-EcoHasProperty $SchemaNode 'minLength') -and $length -lt [int](Get-EcoProperty $SchemaNode 'minLength')) { $null = $Errors.Add("$($Path): string is shorter than minLength.") }
        if ((Test-EcoHasProperty $SchemaNode 'maxLength') -and $length -gt [int](Get-EcoProperty $SchemaNode 'maxLength')) { $null = $Errors.Add("$($Path): string exceeds maxLength.") }
        if (Test-EcoHasProperty $SchemaNode 'pattern') {
            try {
                $regex = [System.Text.RegularExpressions.Regex]::new([string](Get-EcoProperty $SchemaNode 'pattern'),[System.Text.RegularExpressions.RegexOptions]::CultureInvariant,[TimeSpan]::FromMilliseconds(250))
                if (-not $regex.IsMatch([string]$Instance)) { $null = $Errors.Add("$($Path): string does not match pattern.") }
            } catch { $null = $Errors.Add("$($Path): invalid or timed-out schema pattern.") }
        }
        if (Test-EcoHasProperty $SchemaNode 'format') {
            $format = [string](Get-EcoProperty $SchemaNode 'format')
            if ($format -eq 'date') {
                $parsedDate = [DateTime]::MinValue
                $ok = [DateTime]::TryParseExact([string]$Instance,'yyyy-MM-dd',[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::None,[ref]$parsedDate)
                if (-not $ok) { $null = $Errors.Add("$($Path): value is not a valid ISO calendar date.") }
            } elseif ($format -eq 'uri') {
                $parsedUri = $null
                if (-not [Uri]::TryCreate([string]$Instance,[UriKind]::Absolute,[ref]$parsedUri)) { $null = $Errors.Add("$($Path): value is not an absolute URI.") }
            } else { $null = $Errors.Add("$($Path): unsupported format '$format' (fail-closed).") }
        }
    }
    if (($kind -eq 'integer') -or ($kind -eq 'number')) {
        $numeric = [double]$Instance
        if ((Test-EcoHasProperty $SchemaNode 'minimum') -and $numeric -lt [double](Get-EcoProperty $SchemaNode 'minimum')) { $null = $Errors.Add("$($Path): number is below minimum.") }
        if ((Test-EcoHasProperty $SchemaNode 'maximum') -and $numeric -gt [double](Get-EcoProperty $SchemaNode 'maximum')) { $null = $Errors.Add("$($Path): number exceeds maximum.") }
    }
    if ($kind -eq 'array') {
        $count = @($Instance).Count
        if ((Test-EcoHasProperty $SchemaNode 'minItems') -and $count -lt [int](Get-EcoProperty $SchemaNode 'minItems')) { $null = $Errors.Add("$($Path): array has fewer than minItems.") }
        if ((Test-EcoHasProperty $SchemaNode 'maxItems') -and $count -gt [int](Get-EcoProperty $SchemaNode 'maxItems')) { $null = $Errors.Add("$($Path): array exceeds maxItems.") }
        if ((Get-EcoProperty $SchemaNode 'uniqueItems' $false) -eq $true) {
            $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
            for ($i = 0; $i -lt $count; $i++) {
                $key = ConvertTo-EcosystemCanonicalJson $Instance[$i]
                if (-not $seen.Add($key)) { $null = $Errors.Add("$($Path)[$i]: duplicate array item violates uniqueItems.") }
            }
        }
        if (Test-EcoHasProperty $SchemaNode 'items') {
            for ($i = 0; $i -lt $count; $i++) { Test-EcoJsonSchemaNode $Instance[$i] (Get-EcoProperty $SchemaNode 'items') $RootSchema "$Path[$i]" $Errors }
        }
    }
    if ($kind -eq 'object') {
        if (Test-EcoHasProperty $SchemaNode 'required') {
            foreach ($requiredName in (Get-EcoProperty $SchemaNode 'required')) {
                if (-not (Test-EcoHasProperty $Instance ([string]$requiredName))) { $null = $Errors.Add("$($Path): missing required property '$requiredName'.") }
            }
        }
        $properties = Get-EcoProperty $SchemaNode 'properties'
        $known = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        foreach ($name in (Get-EcoPropertyNames $properties)) {
            $null = $known.Add([string]$name)
            if (Test-EcoHasProperty $Instance $name) {
                $propertyValue = $null
                if ($Instance -is [System.Collections.IDictionary]) {
                    foreach ($key in $Instance.Keys) {
                        if ([string]$key -ceq $name) { $propertyValue = $Instance[$key]; break }
                    }
                } else {
                    foreach ($property in $Instance.PSObject.Properties) {
                        if ([string]$property.Name -ceq $name) { $propertyValue = $property.Value; break }
                    }
                }
                $propertySchema = Get-EcoProperty $properties $name
                Test-EcoJsonSchemaNode -Instance $propertyValue -SchemaNode $propertySchema -RootSchema $RootSchema -Path "$Path/$name" -Errors $Errors
            }
        }
        if (Test-EcoHasProperty $SchemaNode 'additionalProperties') {
            $additional = Get-EcoProperty $SchemaNode 'additionalProperties'
            foreach ($name in (Get-EcoPropertyNames $Instance)) {
                if (-not $known.Contains([string]$name)) {
                    if ($additional -is [bool]) {
                        if (-not $additional) { $null = $Errors.Add("$($Path): unknown property '$name' is forbidden.") }
                    } else { Test-EcoJsonSchemaNode (Get-EcoProperty $Instance $name) $additional $RootSchema "$Path/$name" $Errors }
                }
            }
        }
    }
    if (Test-EcoHasProperty $SchemaNode 'allOf') {
        foreach ($subSchema in (Get-EcoProperty $SchemaNode 'allOf')) { Test-EcoJsonSchemaNode $Instance $subSchema $RootSchema $Path $Errors }
    }
    if (Test-EcoHasProperty $SchemaNode 'if') {
        $probe = New-Object System.Collections.ArrayList
        Test-EcoJsonSchemaNode $Instance (Get-EcoProperty $SchemaNode 'if') $RootSchema $Path $probe
        if ($probe.Count -eq 0 -and (Test-EcoHasProperty $SchemaNode 'then')) { Test-EcoJsonSchemaNode $Instance (Get-EcoProperty $SchemaNode 'then') $RootSchema $Path $Errors }
    }
}
function Test-EcosystemJsonSchema {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][AllowNull()][object]$Instance,[Parameter(Mandatory=$true)][object]$Schema)
    $errors = New-Object System.Collections.ArrayList
    Test-EcoSchemaVocabularyNode $Schema '#' $errors
    if ($errors.Count -eq 0) { Test-EcoJsonSchemaNode $Instance $Schema $Schema '$' $errors }
    return [pscustomobject][ordered]@{ valid=($errors.Count -eq 0); errors=@($errors.ToArray()); validator='SHARNOU_OWNED_JSON_SCHEMA_2020_12_SUBSET_FAIL_CLOSED' }
}
function Get-EcoCampaignNodes {
    param([object]$Campaign)
    $nodes = New-Object System.Collections.ArrayList
    foreach ($milestone in (Get-EcoProperty $Campaign 'milestones' @())) {
        $null = $nodes.Add([pscustomobject]@{ id=[string](Get-EcoProperty $milestone 'id'); title=[string](Get-EcoProperty $milestone 'title'); dependsOn=@(Get-EcoProperty $milestone 'dependsOn' @()); scope='DGA'; source=$milestone })
    }
    foreach ($adapter in (Get-EcoProperty $Campaign 'workloadAdapters' @())) {
        $adapterId = [string](Get-EcoProperty $adapter 'adapterId')
        $sourceManifest = Get-EcoProperty $adapter 'sourceManifestSnapshot'
        if ($adapterId -eq 'gfx-campaign-v1' -and $null -ne $sourceManifest) { $workloadMilestones = @(Get-EcoProperty $sourceManifest 'milestones' @()) }
        else { $workloadMilestones = @(Get-EcoProperty $adapter 'milestones' @()) }
        foreach ($milestone in $workloadMilestones) {
            $null = $nodes.Add([pscustomobject]@{ id=[string](Get-EcoProperty $milestone 'id'); title=[string](Get-EcoProperty $milestone 'title'); dependsOn=@(Get-EcoProperty $milestone 'dependsOn' @()); scope=$adapterId; source=$milestone })
        }
    }
    return ,($nodes.ToArray())
}
function Get-EcosystemTopologicalOrder {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][object[]]$Nodes)
    $errors = New-Object System.Collections.ArrayList
    # JSON string identifiers are case-sensitive. Use ordinal dictionaries and
    # sets rather than PowerShell's default case-insensitive hashtables.
    $ordinal = [System.StringComparer]::Ordinal
    $byId = [System.Collections.Generic.Dictionary[string,object]]::new($ordinal)
    $indegree = [System.Collections.Generic.Dictionary[string,int]]::new($ordinal)
    $outgoing = [System.Collections.Generic.Dictionary[string,object]]::new($ordinal)
    foreach ($node in $Nodes) {
        $id = [string]$node.id
        if ([string]::IsNullOrWhiteSpace($id)) { $null = $errors.Add('Milestone ID is empty.'); continue }
        if ($byId.ContainsKey($id)) { $null = $errors.Add("Duplicate milestone ID '$id'."); continue }
        $byId.Add($id,$node)
        $indegree.Add($id,0)
        $outgoing.Add($id,(New-Object System.Collections.ArrayList))
    }
    foreach ($node in $Nodes) {
        $id = [string]$node.id
        if (-not $byId.ContainsKey($id)) { continue }
        $seenDependencies = [System.Collections.Generic.HashSet[string]]::new($ordinal)
        foreach ($dependencyValue in @($node.dependsOn)) {
            $dependency = [string]$dependencyValue
            if (-not $seenDependencies.Add($dependency)) { $null = $errors.Add("Milestone '$id' declares duplicate dependency '$dependency'."); continue }
            if ($dependency -ceq $id) { $null = $errors.Add("Milestone '$id' depends on itself."); continue }
            if (-not $byId.ContainsKey($dependency)) { $null = $errors.Add("Milestone '$id' has dangling dependency '$dependency'."); continue }
            $indegree[$id] = [int]$indegree[$id] + 1
            $null = $outgoing[$dependency].Add($id)
        }
    }
    if ($errors.Count -gt 0) { return [pscustomobject][ordered]@{ valid=$false; topologicalOrder=@(); errors=@($errors.ToArray()); nodeCount=$byId.Count } }
    $ready = New-Object System.Collections.ArrayList; $ordered = New-Object System.Collections.ArrayList
    foreach ($id in $indegree.Keys) { if ($indegree[$id] -eq 0) { $null = $ready.Add([string]$id) } }
    while ($ready.Count -gt 0) {
        $readyArray = [string[]]$ready.ToArray()
        [Array]::Sort($readyArray,$ordinal)
        $next = $readyArray[0]; [void]$ready.Remove($next); $null = $ordered.Add($next)
        $dependents = [string[]]$outgoing[$next].ToArray()
        [Array]::Sort($dependents,$ordinal)
        foreach ($dependent in $dependents) {
            $indegree[$dependent] = [int]$indegree[$dependent] - 1
            if ($indegree[$dependent] -eq 0) { $null = $ready.Add($dependent) }
        }
    }
    if ($ordered.Count -ne $byId.Count) {
        $remaining = [string[]]@($indegree.Keys | Where-Object { $indegree[$_] -gt 0 })
        [Array]::Sort($remaining,$ordinal)
        $null = $errors.Add("Dependency cycle detected among: $($remaining -join ', ').")
    }
    return [pscustomobject][ordered]@{ valid=($errors.Count -eq 0); topologicalOrder=@($ordered.ToArray()); errors=@($errors.ToArray()); nodeCount=$byId.Count }
}
function Get-EcosystemGitBlobSha1 {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][byte[]]$Bytes)
    $header = [System.Text.Encoding]::ASCII.GetBytes(('blob ' + [string]$Bytes.Length + [char]0))
    $buffer = New-Object byte[] ($header.Length + $Bytes.Length)
    [Array]::Copy($header,0,$buffer,0,$header.Length); [Array]::Copy($Bytes,0,$buffer,$header.Length,$Bytes.Length)
    $sha = [System.Security.Cryptography.SHA1]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($buffer)).Replace('-','').ToLowerInvariant()) } finally { $sha.Dispose() }
}
function Test-EcosystemGfxAdapter {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][object]$Adapter)
    $errors = New-Object System.Collections.ArrayList
    $sourceValidation = $null
    $expectedIds = @('GFX-0.1','GFX-0.2','GFX-0.3','GFX-0.4','GFX-0.5','GFX-0.6','GFX-A.1','GFX-A.2','GFX-A.3','GFX-0.7','GFX-0.8')
    $manifest = Get-EcoProperty $Adapter 'sourceManifestSnapshot'; $schema = Get-EcoProperty $Adapter 'sourceSchemaSnapshot'
    if ($null -eq $manifest -or $null -eq $schema) { $null = $errors.Add('GFX adapter must embed both pinned source manifest and source schema snapshots.') }
    else {
        $actualIds = @((Get-EcoProperty $manifest 'milestones' @()) | ForEach-Object { [string](Get-EcoProperty $_ 'id') })
        if (($actualIds -join '|') -cne ($expectedIds -join '|')) { $null = $errors.Add('GFX adapter does not preserve the exact eleven source milestone IDs and order.') }
        if ((@(Get-EcoProperty $Adapter 'sourceMilestoneIds' @()) -join '|') -cne ($expectedIds -join '|')) { $null = $errors.Add('GFX adapter sourceMilestoneIds do not match the pinned source manifest.') }
        foreach ($name in @('schemaVersion','campaignId','repository','defaultBranch','requestedMode','activation','executionPolicy','generationRequirements','milestones','globalAcceptance','continuousImprovement')) {
            if (-not (Test-EcoHasProperty $manifest $name)) { $null = $errors.Add("GFX source snapshot is missing '$name'.") }
        }
        foreach ($milestone in (Get-EcoProperty $manifest 'milestones' @())) {
            foreach ($name in @('id','dependsOn','allowedPaths','acceptanceGates','hardStops','requiresRealWindowsRuntimeEvidence','requiresPhysicalGpuEvidence','requiredOwnerDecisions')) {
                if (-not (Test-EcoHasProperty $milestone $name)) { $null = $errors.Add("GFX milestone '$(Get-EcoProperty $milestone 'id')' lost required gate field '$name'.") }
            }
            $milestonePaths = @(Get-EcoProperty $milestone 'allowedPaths' @())
            if ($milestonePaths.Count -eq 0) { $null = $errors.Add("GFX milestone '$(Get-EcoProperty $milestone 'id')' has no preserved allowed-path list.") }
            foreach ($allowedPath in $milestonePaths) {
                $pathText = [string]$allowedPath
                if ($pathText -cnotmatch '^(?!/)(?!.*\.\.)(?!.*:)[A-Za-z0-9._*/-]+\z') {
                    $null = $errors.Add("GFX milestone '$(Get-EcoProperty $milestone 'id')' contains an unsafe allowed path '$pathText'.")
                }
            }
        }
        if ((ConvertTo-EcosystemCanonicalJson (Get-EcoProperty $manifest 'continuousImprovement')) -cne (ConvertTo-EcosystemCanonicalJson (Get-EcoProperty $Adapter 'sourceContinuousImprovementPolicy'))) {
            $null = $errors.Add('GFX continuous-improvement policy differs from the pinned source snapshot.')
        }
        foreach ($flag in @('preserveSourceDependencies','preserveAllowedPaths','preservePhysicalGpuGates','preserveOwnerDecisionGates','preserveHardStops')) {
            if ((Get-EcoProperty $Adapter $flag) -ne $true) { $null = $errors.Add("GFX adapter must preserve $flag.") }
        }
        if ((Get-EcoProperty $Adapter 'sourceGitBlobSha') -cne '0797f2923ef2daf51d2ee6339111ab2ece7bf381') { $null = $errors.Add('GFX source manifest blob pin mismatch.') }
        if ((Get-EcoProperty $Adapter 'sourceSchemaGitBlobSha') -cne 'fd2bf0dfd47383dde6751ca4dfa35131e28331fa') { $null = $errors.Add('GFX source schema blob pin mismatch.') }
        if ((Get-EcoProperty $Adapter 'sourceHeadSha') -cne '9db82798bd3e4f97f16cbfa74baee85687932ce1') { $null = $errors.Add('GFX source head pin mismatch.') }
        $roundTrip = ConvertFrom-Json -InputObject (ConvertTo-EcosystemCanonicalJson $manifest) -AsHashtable -DateKind String -ErrorAction Stop
        if ((ConvertTo-EcosystemCanonicalJson $roundTrip) -cne (ConvertTo-EcosystemCanonicalJson $manifest)) { $null = $errors.Add('GFX source manifest canonical round-trip identity failed.') }
        $roundTripSchema = ConvertFrom-Json -InputObject (ConvertTo-EcosystemCanonicalJson $schema) -AsHashtable -DateKind String -ErrorAction Stop
        if ((ConvertTo-EcosystemCanonicalJson $roundTripSchema) -cne (ConvertTo-EcosystemCanonicalJson $schema)) { $null = $errors.Add('GFX source schema canonical round-trip identity failed.') }
        $sourceValidation = Test-EcosystemJsonSchema -Instance $manifest -Schema $schema
        foreach ($sourceError in $sourceValidation.errors) { $null = $errors.Add("GFX source manifest/schema validation: $sourceError") }
    }
    return [pscustomobject][ordered]@{
        valid=($errors.Count -eq 0); errors=@($errors.ToArray()); milestoneIds=@($expectedIds); milestoneCount=$expectedIds.Count
        qualification='STRUCTURAL_SNAPSHOT_AND_CANONICAL_ROUND_TRIP_ONLY'; sourceManifestSchemaValid=($null -ne $sourceValidation -and $sourceValidation.valid); liveSourceReFetch='NOT_RUN'; sourceSchemaStandardsExecution='NOT_RUN'
    }
}
function Get-EcoVerifiedApiSnapshot {
    param(
        [AllowNull()][object]$Snapshot,
        [string]$ExpectedRepository,
        [long]$ExpectedNumber,
        [ValidateSet('pull_request','workflow_run')][string]$SnapshotKind
    )
    $errors = New-Object System.Collections.ArrayList
    if ($null -eq $Snapshot) {
        $null = $errors.Add('Required independent API response snapshot is absent.')
        return [pscustomobject][ordered]@{ valid=$false; errors=@($errors.ToArray()); payload=$null; responseSha256='' }
    }

    $expectedSchema = 'sharnou.devagent.github-api-snapshot/1'
    $expectedSource = if ($SnapshotKind -eq 'pull_request') { 'GITHUB_PULL_REQUEST_API_SNAPSHOT' } else { 'GITHUB_ACTIONS_RUN_API_SNAPSHOT' }
    $expectedPath = if ($SnapshotKind -eq 'pull_request') { "pulls/$ExpectedNumber" } else { "actions/runs/$ExpectedNumber" }
    $expectedUrl = "https://api.github.com/repos/$ExpectedRepository/$expectedPath"

    if ((Get-EcoProperty $Snapshot 'schemaVersion') -cne $expectedSchema) { $null = $errors.Add('Unsupported API snapshot schema version.') }
    if ((Get-EcoProperty $Snapshot 'snapshotKind') -cne $SnapshotKind) { $null = $errors.Add('API snapshot kind mismatch.') }
    if ((Get-EcoProperty $Snapshot 'source') -cne $expectedSource) { $null = $errors.Add('API snapshot source type mismatch.') }
    if ((Get-EcoProperty $Snapshot 'repository') -cne $ExpectedRepository) { $null = $errors.Add('API snapshot repository mismatch.') }
    if ([long](Get-EcoProperty $Snapshot 'number' 0) -ne $ExpectedNumber) { $null = $errors.Add('API snapshot resource number mismatch.') }
    if ((Get-EcoProperty $Snapshot 'sourceUrl') -cne $expectedUrl) { $null = $errors.Add('API snapshot URL does not match the expected repository/resource endpoint.') }
    if ((Get-EcoProperty $Snapshot 'httpMethod') -cne 'GET') { $null = $errors.Add('API snapshot HTTP method must be GET; mutation methods are not accepted.') }
    if ([int](Get-EcoProperty $Snapshot 'responseStatus' 0) -ne 200) { $null = $errors.Add('API snapshot HTTP response status must be 200.') }

    $capturedAt = [string](Get-EcoProperty $Snapshot 'capturedAtUtc' '')
    $capturedTime = [DateTimeOffset]::MinValue
    if (-not [DateTimeOffset]::TryParse($capturedAt,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::AssumeUniversal,[ref]$capturedTime)) {
        $null = $errors.Add('API snapshot capture timestamp is missing or invalid.')
    }

    $responseBody = [string](Get-EcoProperty $Snapshot 'responseBody' '')
    if ([string]::IsNullOrWhiteSpace($responseBody)) {
        $null = $errors.Add('API snapshot response body is empty.')
        return [pscustomobject][ordered]@{ valid=$false; errors=@($errors.ToArray()); payload=$null; responseSha256='' }
    }
    if ($responseBody.Length -gt 1048576) { $null = $errors.Add('API snapshot response body exceeds the one-megabyte bound.') }

    $responseSha256 = ''
    try {
        $utf8 = New-Object System.Text.UTF8Encoding($false,$true)
        $responseBytes = $utf8.GetBytes($responseBody)
        if ($responseBytes.Length -gt 1048576) { $null = $errors.Add('API snapshot response body exceeds the one-megabyte UTF-8 byte bound.') }
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try { $responseSha256 = ([BitConverter]::ToString($sha.ComputeHash($responseBytes))).Replace('-','').ToLowerInvariant() }
        finally { $sha.Dispose() }
    } catch {
        $null = $errors.Add("API snapshot response body could not be hashed as strict UTF-8: $($_.Exception.Message)")
    }

    $declaredSha256 = [string](Get-EcoProperty $Snapshot 'responseSha256' '')
    if ($declaredSha256 -notmatch '^[0-9a-f]{64}$' -or $declaredSha256 -cne $responseSha256) {
        $null = $errors.Add('API snapshot response SHA-256 is missing, malformed, or differs from the response-body bytes.')
    }

    $payload = $null
    try { $payload = ConvertFrom-Json -InputObject $responseBody -AsHashtable -DateKind String -ErrorAction Stop }
    catch { $null = $errors.Add("API snapshot response body is not valid JSON: $($_.Exception.Message)") }

    if ($null -ne $payload) {
        if ($SnapshotKind -eq 'pull_request') {
            if ([long](Get-EcoProperty $payload 'number' 0) -ne $ExpectedNumber) {
                $null = $errors.Add('Pull-request API payload number does not match its snapshot key.')
            }
            $baseRepository = Get-EcoProperty (Get-EcoProperty $payload 'base') 'repo'
            $headRepository = Get-EcoProperty (Get-EcoProperty $payload 'head') 'repo'
            if ((Get-EcoProperty $baseRepository 'full_name') -cne $ExpectedRepository) {
                $null = $errors.Add('Pull-request API base repository identity does not match the expected repository.')
            }
            $headRepositoryName = [string](Get-EcoProperty $headRepository 'full_name' '')
            if ($headRepositoryName -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') {
                $null = $errors.Add('Pull-request API head repository identity is missing or malformed.')
            }
        } else {
            if ([long](Get-EcoProperty $payload 'id' 0) -ne $ExpectedNumber) {
                $null = $errors.Add('Workflow-run API payload ID does not match its snapshot key.')
            }
            $repositoryName = [string](Get-EcoProperty (Get-EcoProperty $payload 'repository') 'full_name' '')
            if ($repositoryName -cne $ExpectedRepository) {
                $null = $errors.Add('Workflow-run API repository identity does not match the expected repository.')
            }
        }
    }
    return [pscustomobject][ordered]@{
        valid=($errors.Count -eq 0)
        errors=@($errors.ToArray())
        payload=$payload
        responseSha256=$responseSha256
        capturedAtUtc=$capturedAt
        sourceUrl=$expectedUrl
    }
}

function Test-EcosystemEvidenceObject {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object]$Evidence,
        [Parameter(Mandatory=$true)][string]$ExpectedRepository,
        [Parameter(Mandatory=$true)][int]$ExpectedNumber,
        [AllowNull()][object]$ReferenceSnapshot=$null,
        [AllowNull()][object]$WorkflowSnapshot=$null,
        [string[]]$RequiredArtifacts=@(),
        [string]$ExpectedHeadSha='',
        [bool]$RequireIndependentReview=$true,
        [bool]$RequireOwnerAcceptance=$true
    )
    $errors = New-Object System.Collections.ArrayList
    $stale = $false
    $workflowState = 'INCONCLUSIVE'
    $workflowCheck = $null

    if ((Get-EcoProperty $Evidence 'schemaVersion') -cne 'sharnou.devagent.ecosystem-pr-evidence/1') { $null = $errors.Add('Unsupported evidence schema version.') }
    if ((Get-EcoProperty $Evidence 'repository') -cne $ExpectedRepository) { $null = $errors.Add('Evidence repository identity mismatch.') }
    if ([int](Get-EcoProperty $Evidence 'number' 0) -ne $ExpectedNumber) { $null = $errors.Add('Evidence PR number mismatch.') }

    $referenceCheck = Get-EcoVerifiedApiSnapshot -Snapshot $ReferenceSnapshot -ExpectedRepository $ExpectedRepository -ExpectedNumber $ExpectedNumber -SnapshotKind 'pull_request'
    foreach ($message in $referenceCheck.errors) { $null = $errors.Add("PR reference snapshot: $message") }
    $referencePayload = $referenceCheck.payload
    $referenceHeadSha = ''
    $referenceBaseSha = ''
    $referenceHeadBranch = ''
    $referenceBaseBranch = ''
    $referenceState = ''
    $referenceDraft = $false
    $referenceMerged = $false

    if ($null -ne $referencePayload) {
        $referenceBase = Get-EcoProperty $referencePayload 'base'
        $referenceHead = Get-EcoProperty $referencePayload 'head'
        $referenceHeadSha = [string](Get-EcoProperty $referenceHead 'sha' '')
        $referenceBaseSha = [string](Get-EcoProperty $referenceBase 'sha' '')
        $referenceHeadBranch = [string](Get-EcoProperty $referenceHead 'ref' '')
        $referenceBaseBranch = [string](Get-EcoProperty $referenceBase 'ref' '')
        $referenceState = [string](Get-EcoProperty $referencePayload 'state' '')
        $referenceDraft = [bool](Get-EcoProperty $referencePayload 'draft' $false)
        $referenceMerged = [bool](Get-EcoProperty $referencePayload 'merged' $false)
    }

    if ((Get-EcoProperty $Evidence 'state') -cne $referenceState -or (Get-EcoProperty $Evidence 'draft') -ne $referenceDraft -or (Get-EcoProperty $Evidence 'merged') -ne $referenceMerged) {
        $null = $errors.Add('Evidence open/draft/merged state differs from the independently supplied PR API response.')
    }
    if ((Get-EcoProperty $Evidence 'baseBranch') -cne $referenceBaseBranch) { $null = $errors.Add('Evidence PR base branch differs from the PR API response.') }
    if ((Get-EcoProperty $Evidence 'baseSha') -cne $referenceBaseSha) { $null = $errors.Add('Evidence PR base SHA differs from the PR API response.') }
    if ((Get-EcoProperty $Evidence 'headBranch') -cne $referenceHeadBranch) { $null = $errors.Add('Evidence PR head branch differs from the PR API response.') }

    $headSha = [string](Get-EcoProperty $Evidence 'headSha' '')
    if ($headSha -notmatch '^[0-9a-f]{40}$' -or $referenceHeadSha -notmatch '^[0-9a-f]{40}$') {
        $null = $errors.Add('PR exact head SHA is missing or malformed.')
        $stale = $true
    } elseif ($headSha -cne $referenceHeadSha) {
        $null = $errors.Add('Evidence PR head SHA differs from the independently supplied current PR API response.')
        $stale = $true
    }
    if (-not [string]::IsNullOrWhiteSpace($ExpectedHeadSha) -and $referenceHeadSha -cne $ExpectedHeadSha) {
        $null = $errors.Add('Current PR head SHA differs from the exact head pinned by the workload milestone.')
        $stale = $true
    }
    foreach ($field in @('commitSha','testedHeadSha')) {
        $value = [string](Get-EcoProperty $Evidence $field '')
        if ($value -notmatch '^[0-9a-f]{40}$') {
            $null = $errors.Add("$field is missing or malformed.")
            $stale = $true
        } elseif ($value -cne $referenceHeadSha) {
            $null = $errors.Add("$field does not match the independently supplied PR API head.")
            $stale = $true
        }
    }

    $runId = [long](Get-EcoProperty $Evidence 'workflowRunId' 0)
    if ($runId -le 0) {
        $workflowState = 'NOT_RUN'
        $null = $errors.Add('Exact-head workflow run has not been captured.')
    } elseif ($null -eq $WorkflowSnapshot) {
        $workflowState = 'INCONCLUSIVE'
        $null = $errors.Add('Workflow-run API response snapshot is missing; status and head association are unverified.')
    } else {
        $workflowCheck = Get-EcoVerifiedApiSnapshot -Snapshot $WorkflowSnapshot -ExpectedRepository $ExpectedRepository -ExpectedNumber ([long]$runId) -SnapshotKind 'workflow_run'
        foreach ($message in $workflowCheck.errors) { $null = $errors.Add("Workflow-run snapshot: $message") }
        $workflowPayload = $workflowCheck.payload
        if ($null -eq $workflowPayload) {
            $workflowState = 'INCONCLUSIVE'
        } else {
            $runHeadSha = [string](Get-EcoProperty $workflowPayload 'head_sha' '')
            $runHeadBranch = [string](Get-EcoProperty $workflowPayload 'head_branch' '')
            $runStatus = ([string](Get-EcoProperty $workflowPayload 'status' '')).ToLowerInvariant()
            $runConclusion = ([string](Get-EcoProperty $workflowPayload 'conclusion' '')).ToLowerInvariant()
            $prHeadObject = Get-EcoProperty $referencePayload 'head'
            $prHeadRepository = Get-EcoProperty $prHeadObject 'repo'
            $workflowHeadRepository = Get-EcoProperty $workflowPayload 'head_repository'
            $prHeadRepositoryName = [string](Get-EcoProperty $prHeadRepository 'full_name' '')
            $workflowHeadRepositoryName = [string](Get-EcoProperty $workflowHeadRepository 'full_name' '')
            if ([string]::IsNullOrWhiteSpace($workflowHeadRepositoryName) -or $workflowHeadRepositoryName -cne $prHeadRepositoryName) {
                $workflowState = 'BLOCKED'
                $null = $errors.Add('Workflow-run head repository differs from the PR head repository.')
            } elseif ($runHeadBranch -cne $referenceHeadBranch) {
                $workflowState = 'BLOCKED'
                $null = $errors.Add('Workflow-run head branch differs from the PR source branch.')
            } elseif ($runHeadSha -cne $referenceHeadSha) {
                $workflowState = 'STALE'
                $stale = $true
                $null = $errors.Add('Workflow-run head SHA differs from the independently supplied PR head SHA.')
            } elseif (@('queued','requested','waiting','in_progress','pending') -contains $runStatus) {
                $workflowState = 'IN_PROGRESS'
                $null = $errors.Add('Exact-head workflow is still running and cannot qualify.')
            } elseif ($runStatus -eq 'completed' -and $runConclusion -eq 'success') {
                $workflowState = 'SUCCESS'
            } elseif ($runStatus -eq 'completed' -and @('failure','cancelled','timed_out','action_required','startup_failure','stale') -contains $runConclusion) {
                $workflowState = 'BLOCKED'
                $null = $errors.Add('Exact-head workflow completed without success.')
            } else {
                $workflowState = 'INCONCLUSIVE'
                $null = $errors.Add('Workflow status/conclusion is missing or not a recognized completed result.')
            }
        }
    }

    $totals = Get-EcoProperty $Evidence 'testTotals'
    $passed = [int](Get-EcoProperty $totals 'passed' -1)
    $failed = [int](Get-EcoProperty $totals 'failed' -1)
    $skipped = [int](Get-EcoProperty $totals 'skipped' -1)
    $total = [int](Get-EcoProperty $totals 'total' -1)
    if ($passed -le 0 -or $failed -ne 0 -or $skipped -ne 0 -or $total -ne ($passed + $failed + $skipped)) {
        $null = $errors.Add('Test totals are missing, inconsistent, failed, or include skipped assertions.')
    }

    $artifacts = @(Get-EcoProperty $Evidence 'artifacts' @())
    foreach ($requiredName in $RequiredArtifacts) {
        $matches = @($artifacts | Where-Object { (Get-EcoProperty $_ 'name') -ceq $requiredName })
        if ($matches.Count -eq 0) { $null = $errors.Add("Required artifact '$requiredName' is missing."); continue }
        $artifact = $matches[0]
        if ((Get-EcoProperty $artifact 'downloadState') -cne 'DOWNLOADED') { $null = $errors.Add("Required artifact '$requiredName' was not downloaded.") }
        $digest = [string](Get-EcoProperty $artifact 'sha256' '')
        $verified = [string](Get-EcoProperty $artifact 'verifiedSha256' '')
        if ($digest -notmatch '^[0-9a-f]{64}$' -or $verified -notmatch '^[0-9a-f]{64}$' -or $digest -cne $verified) {
            $null = $errors.Add("Required artifact '$requiredName' has a missing, malformed, or mismatched SHA-256 digest.")
        }
    }

    if ($RequireIndependentReview) {
        $review = Get-EcoProperty $Evidence 'independentReview'
        if ((Get-EcoProperty $review 'status') -cne 'PASS' -or (Get-EcoProperty $review 'reviewedHeadSha') -cne $referenceHeadSha) {
            $null = $errors.Add('Independent review is absent, non-passing, or bound to another exact PR head.')
        }
        $reviewDigest = [string](Get-EcoProperty $review 'reportSha256' '')
        $verifiedReviewDigest = [string](Get-EcoProperty $review 'verifiedReportSha256' '')
        if ($reviewDigest -notmatch '^[0-9a-f]{64}$' -or $verifiedReviewDigest -cne $reviewDigest) {
            $null = $errors.Add('Independent review report digest is missing or mismatched.')
        }
    }

    $ownerAcceptancePending = $false
    if ($RequireOwnerAcceptance) {
        $acceptance = Get-EcoProperty $Evidence 'ownerAcceptance'
        if ((Get-EcoProperty $acceptance 'status') -cne 'RECORDED' -or (Get-EcoProperty $acceptance 'acceptedHeadSha') -cne $referenceHeadSha) {
            $ownerAcceptancePending = $true
        } else {
            $sourceUrl = [string](Get-EcoProperty $acceptance 'sourceRecordUrl' '')
            $parsedUrl = $null
            if (-not [Uri]::TryCreate($sourceUrl,[UriKind]::Absolute,[ref]$parsedUrl) -or $parsedUrl.Scheme -cne 'https' -or $parsedUrl.Host -cne 'github.com') {
                $null = $errors.Add('Recorded owner acceptance must reference an HTTPS GitHub record.')
            }
        }
    }

    $status = 'ACCEPTED'
    if (-not $referenceCheck.valid) { $status = 'BLOCKED' }
    elseif ($stale) { $status = 'STALE' }
    elseif (@('NOT_RUN','IN_PROGRESS','INCONCLUSIVE','BLOCKED') -contains $workflowState) { $status = $workflowState }
    elseif ($errors.Count -gt 0) { $status = 'BLOCKED' }
    else {
        # DGA-0.2 validates supplied PR/workflow snapshots, but it does not fetch or
        # verify GitHub review records or owner-acceptance comments. Never promote
        # a self-reported review/acceptance envelope to ACCEPTED at this layer.
        $status = 'OWNER_REVIEW'
    }

    return [pscustomobject][ordered]@{
        valid=($errors.Count -eq 0)
        status=$status
        qualificationBoundary='REVIEW_AND_OWNER_API_PROVENANCE_PENDING'
        errors=@($errors.ToArray())
        repository=$ExpectedRepository
        number=$ExpectedNumber
        exactHeadSha=$referenceHeadSha
        workflowRunId=$runId
        workflowState=$workflowState
        referenceSnapshotSha256=$referenceCheck.responseSha256
        workflowSnapshotSha256=$(if ($null -ne $WorkflowSnapshot -and $null -ne $workflowCheck) { $workflowCheck.responseSha256 } else { '' })
        passed=$passed
        failed=$failed
        skipped=$skipped
        artifactCount=$artifacts.Count
        independentReviewRequired=$RequireIndependentReview
        ownerAcceptanceRequired=$RequireOwnerAcceptance
        ownerAcceptancePending=$ownerAcceptancePending
        sourceRetrievalPerformed='NO_NETWORK_READS_IN_DGA_0_2'
    }
}
function Test-EcosystemCampaignObject {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][object]$Campaign,[Parameter(Mandatory=$true)][object]$Schema)
    $schemaResult = Test-EcosystemJsonSchema -Instance $Campaign -Schema $Schema
    $errors = New-Object System.Collections.ArrayList
    foreach ($message in $schemaResult.errors) { $null = $errors.Add([string]$message) }
    $repositories = @((Get-EcoProperty $Campaign 'repositoryPins' @()) | ForEach-Object { [string](Get-EcoProperty $_ 'repository') })
    if ($repositories.Count -ne 4 -or @($repositories | Select-Object -Unique).Count -ne 4) { $null = $errors.Add('Exactly four unique repository pins are required.') }
    foreach ($repository in @('Sharnou/Sharnou-Compiler','Sharnou/Sharnou-IDE','Sharnou/Sharnou-Engine','Sharnou/Honour-War')) {
        if ($repositories -cnotcontains $repository) { $null = $errors.Add("Missing repository pin: $repository.") }
    }
    $policy = Get-EcoProperty $Campaign 'executionPolicy'
    foreach ($pair in @(@('directDefaultBranchWrites',$false),@('arbitraryCommands',$false),@('automaticMerge',$false),@('automaticRelease',$false),@('downloadedExecutableExecution',$false),@('credentialsInPromptsOrModelContext',$false),@('signupRequired',$false),@('failClosedOnUnknownSchemaOrCapability',$true))) {
        if ((Get-EcoProperty $policy $pair[0]) -ne $pair[1]) { $null = $errors.Add("Execution policy invariant failed: $($pair[0]).") }
    }
    foreach ($name in @('modelFacingProcessExecution','autonomousGitHubWrites')) { if ((Get-EcoProperty $policy $name) -cne 'DISABLED') { $null = $errors.Add("$name must remain DISABLED.") } }
    $adapterIds = @((Get-EcoProperty $Campaign 'workloadAdapters' @()) | ForEach-Object { [string](Get-EcoProperty $_ 'adapterId') })
    foreach ($requiredAdapter in @('gfx-campaign-v1','pixel-art-engine-v1','hybrid-25d-engine-v1','sharnou-engine-ide-honourwar-v1')) {
        if ($adapterIds -cnotcontains $requiredAdapter) { $null = $errors.Add("Required workload adapter is missing: $requiredAdapter.") }
    }
    $gfx = @((Get-EcoProperty $Campaign 'workloadAdapters' @()) | Where-Object { (Get-EcoProperty $_ 'adapterId') -ceq 'gfx-campaign-v1' }) | Select-Object -First 1
    if ($null -ne $gfx) { $gfxResult = Test-EcosystemGfxAdapter -Adapter $gfx; foreach ($message in $gfxResult.errors) { $null = $errors.Add("GFX adapter: $message") } }
    $pixel = @((Get-EcoProperty $Campaign 'workloadAdapters' @()) | Where-Object { (Get-EcoProperty $_ 'adapterId') -ceq 'pixel-art-engine-v1' }) | Select-Object -First 1
    $pixelIds = @((Get-EcoProperty $pixel 'milestones' @()) | ForEach-Object { [string](Get-EcoProperty $_ 'id') })
    if (($pixelIds -join '|') -cne 'PA-0.1|PA-0.2|PA-0.3|PA-0.4|PA-0.5|PA-0.6') { $null = $errors.Add('Pixel Art adapter must preserve PA-0.1 through PA-0.6 as a separate track.') }
    $hybrid = @((Get-EcoProperty $Campaign 'workloadAdapters' @()) | Where-Object { (Get-EcoProperty $_ 'adapterId') -ceq 'hybrid-25d-engine-v1' }) | Select-Object -First 1
    $hybridIds = @((Get-EcoProperty $hybrid 'milestones' @()) | ForEach-Object { [string](Get-EcoProperty $_ 'id') })
    if (($hybridIds -join '|') -cne 'H25-0.1|H25-0.2|H25-0.3|H25-0.4|H25-0.5|H25-0.6') { $null = $errors.Add('Hybrid 2.5D adapter must preserve H25-0.1 through H25-0.6 as a separate track.') }
    $nodes = Get-EcoCampaignNodes $Campaign
    $dag = Get-EcosystemTopologicalOrder -Nodes $nodes
    foreach ($message in $dag.errors) { $null = $errors.Add([string]$message) }
    return [pscustomobject][ordered]@{
        valid=($errors.Count -eq 0); errors=@($errors.ToArray()); milestoneCount=$nodes.Count
        dgaMilestoneCount=@((Get-EcoProperty $Campaign 'milestones' @())).Count
        workloadMilestoneCount=$nodes.Count - @((Get-EcoProperty $Campaign 'milestones' @())).Count
        topologicalOrder=@($dag.topologicalOrder); schemaValidator=$schemaResult.validator
        gfxAdapter=$(if ($null -ne $gfx) { $gfxResult } else { $null })
    }
}
function Get-EcosystemCampaignPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object]$Campaign,
        [Parameter(Mandatory=$true)][object]$Validation,
        [object[]]$EvidenceRecords=@(),
        [object[]]$ReferenceSnapshots=@(),
        [object[]]$WorkflowSnapshots=@()
    )
    if (-not $Validation.valid) { throw 'Cannot plan an invalid ecosystem campaign.' }
    # Reject ambiguous records before any readiness calculation.
    $evidenceKeys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($record in $EvidenceRecords) {
        $key = ([string](Get-EcoProperty $record 'repository')) + '|' + [string](Get-EcoProperty $record 'number')
        if (-not $evidenceKeys.Add($key)) { throw "Duplicate evidence record for $key." }
    }
    $referenceKeys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($snapshot in $ReferenceSnapshots) {
        $key = ([string](Get-EcoProperty $snapshot 'repository')) + '|' + [string](Get-EcoProperty $snapshot 'number') + '|' + [string](Get-EcoProperty $snapshot 'snapshotKind')
        if (-not $referenceKeys.Add($key)) { throw "Duplicate PR reference snapshot for $key." }
    }
    $workflowKeys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($snapshot in $WorkflowSnapshots) {
        $key = ([string](Get-EcoProperty $snapshot 'repository')) + '|' + [string](Get-EcoProperty $snapshot 'number') + '|' + [string](Get-EcoProperty $snapshot 'snapshotKind')
        if (-not $workflowKeys.Add($key)) { throw "Duplicate workflow snapshot for $key." }
    }

    $nodeResult = Get-EcoCampaignNodes $Campaign
    $nodes = @($nodeResult)
    $ordinal = [System.StringComparer]::Ordinal
    $nodeById = [System.Collections.Generic.Dictionary[string,object]]::new($ordinal)
    foreach ($node in $nodes) { $nodeById.Add([string]$node.id,$node) }
    $accepted = [System.Collections.Generic.Dictionary[string,bool]]::new($ordinal)
    $items = New-Object System.Collections.ArrayList

    $gfxAdapter = @((Get-EcoProperty $Campaign 'workloadAdapters' @()) | Where-Object { (Get-EcoProperty $_ 'adapterId') -ceq 'gfx-campaign-v1' }) | Select-Object -First 1
    $gfxRepository = [string](Get-EcoProperty (Get-EcoProperty $gfxAdapter 'sourceManifestSnapshot') 'repository' '')

    foreach ($id in $Validation.topologicalOrder) {
        if (-not $nodeById.ContainsKey($id)) { continue }
        $node = $nodeById[$id]
        $source = $node.source
        $scope = [string]$node.scope
        $dependenciesAccepted = $true
        foreach ($dep in @($node.dependsOn)) {
            if (-not $accepted.ContainsKey([string]$dep) -or -not $accepted[[string]$dep]) { $dependenciesAccepted = $false }
        }

        $state = 'NOT_RUN'
        $reasons = New-Object System.Collections.ArrayList
        if (-not $dependenciesAccepted) {
            $state = 'DEFERRED'
            $null = $reasons.Add('One or more predecessor milestones lack qualified exact-head acceptance evidence.')
        } else {
            $candidateRecords = New-Object System.Collections.ArrayList
            $referenceOnlyCount = 0
            $expectedHeadSha = ''

            if ($scope -ceq 'DGA') {
                foreach ($record in @(Get-EcoProperty $source 'records' @())) {
                    if ((Get-EcoProperty $record 'kind') -cne 'pull_request') { continue }
                    if (Test-EcoHasProperty $record 'role') { $referenceOnlyCount++; continue }
                    $null = $candidateRecords.Add($record)
                }
            } elseif ($scope -ceq 'gfx-campaign-v1') {
                $gfxPrNumber = [int](Get-EcoProperty $source 'existingPullRequest' 0)
                if ($gfxPrNumber -gt 0) {
                    $null = $candidateRecords.Add([pscustomobject]@{ repository=$gfxRepository; number=$gfxPrNumber })
                    $expectedHeadSha = [string](Get-EcoProperty $source 'sourceHeadSha' '')
                }
            }

            $declaredStatus = [string](Get-EcoProperty $source 'status' '')
            if ($declaredStatus -ceq 'CANDIDATE_SEQUENCE_INCOMPLETE') {
                $state = 'INCONCLUSIVE'
                $null = $reasons.Add('The declared implementation candidate sequence is incomplete; one component PR cannot qualify the whole milestone.')
            } elseif ($candidateRecords.Count -gt 0) {
                $checks = New-Object System.Collections.ArrayList
                $missingEvidence = $false
                foreach ($candidateRecord in $candidateRecords) {
                    $expectedRepository = [string](Get-EcoProperty $candidateRecord 'repository' '')
                    $expectedNumber = [int](Get-EcoProperty $candidateRecord 'number' 0)
                    $evidenceMatches = @($EvidenceRecords | Where-Object {
                        (Get-EcoProperty $_ 'repository') -ceq $expectedRepository -and [int](Get-EcoProperty $_ 'number' 0) -eq $expectedNumber
                    })
                    if ($evidenceMatches.Count -eq 0) {
                        $missingEvidence = $true
                        $null = $reasons.Add("Required candidate PR $expectedRepository#$expectedNumber has no exact-head evidence record.")
                        continue
                    }
                    $candidate = $evidenceMatches[0]
                    $referenceMatches = @($ReferenceSnapshots | Where-Object {
                        (Get-EcoProperty $_ 'repository') -ceq $expectedRepository -and [int](Get-EcoProperty $_ 'number' 0) -eq $expectedNumber -and (Get-EcoProperty $_ 'snapshotKind') -ceq 'pull_request'
                    })
                    $referenceSnapshot = if ($referenceMatches.Count -gt 0) { $referenceMatches[0] } else { $null }
                    $workflowRunId = [long](Get-EcoProperty $candidate 'workflowRunId' 0)
                    $workflowSnapshot = $null
                    if ($workflowRunId -gt 0) {
                        $workflowMatches = @($WorkflowSnapshots | Where-Object {
                            (Get-EcoProperty $_ 'repository') -ceq $expectedRepository -and [long](Get-EcoProperty $_ 'number' 0) -eq $workflowRunId -and (Get-EcoProperty $_ 'snapshotKind') -ceq 'workflow_run'
                        })
                        if ($workflowMatches.Count -gt 0) { $workflowSnapshot = $workflowMatches[0] }
                    }
                    $candidateExpectedHead = if ($scope -ceq 'gfx-campaign-v1') { $expectedHeadSha } else { '' }
                    $check = Test-EcosystemEvidenceObject -Evidence $candidate -ExpectedRepository $expectedRepository -ExpectedNumber $expectedNumber -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot -RequiredArtifacts @((Get-EcoProperty $candidate 'requiredArtifacts' @())) -ExpectedHeadSha $candidateExpectedHead -RequireIndependentReview $true -RequireOwnerAcceptance $true
                    $null = $checks.Add($check)
                    foreach ($message in $check.errors) { $null = $reasons.Add("${expectedRepository}#${expectedNumber}: $message") }
                }
                if (@($checks | Where-Object { $_.status -eq 'BLOCKED' }).Count -gt 0) {
                    $state = 'BLOCKED'
                } elseif (@($checks | Where-Object { $_.status -eq 'STALE' }).Count -gt 0) {
                    $state = 'STALE'
                } elseif (@($checks | Where-Object { $_.status -eq 'IN_PROGRESS' }).Count -gt 0) {
                    $state = 'IN_PROGRESS'
                } elseif ($missingEvidence) {
                    $state = 'NOT_RUN'
                } elseif (@($checks | Where-Object { $_.status -eq 'NOT_RUN' }).Count -gt 0) {
                    $state = 'NOT_RUN'
                } elseif (@($checks | Where-Object { $_.status -eq 'INCONCLUSIVE' }).Count -gt 0) {
                    $state = 'INCONCLUSIVE'
                } elseif (@($checks | Where-Object { $_.status -eq 'OWNER_REVIEW' }).Count -gt 0) {
                    $state = 'OWNER_REVIEW'
                } elseif (@($checks | Where-Object { $_.status -ne 'ACCEPTED' }).Count -eq 0) {
                    $state = 'ACCEPTED'
                } else {
                    $state = 'INCONCLUSIVE'
                    $null = $reasons.Add('Candidate PR evidence set could not be reduced to one recognized qualification state.')
                }
            } elseif ($referenceOnlyCount -gt 0) {
                $state = 'INCONCLUSIVE'
                $null = $reasons.Add('Only specialized or reference-only PR records exist; no universal candidate PR is declared for this milestone.')
            } else {
                $state = 'READY'
                $null = $reasons.Add('Predecessors are evidence-qualified; no implementation candidate is recorded yet.')
            }
        }

        $accepted[$id] = ($state -eq 'ACCEPTED')
        $null = $items.Add([pscustomobject][ordered]@{
            id=[string]$node.id
            title=[string]$node.title
            scope=$scope
            declaredStatus=[string](Get-EcoProperty $source 'status' '')
            state=$state
            dependencies=@($node.dependsOn)
            reasons=@($reasons.ToArray())
        })
    }

    $itemArray = @($items.ToArray())
    return [pscustomobject][ordered]@{
        schemaVersion='sharnou.devagent.ecosystem-plan/1'
        campaignId=[string](Get-EcoProperty $Campaign 'campaignId')
        campaignState='DECLARATIVE_PLANNING_AND_EVIDENCE_VALIDATION'
        topologicalOrder=@($Validation.topologicalOrder)
        readyMilestones=@($itemArray | Where-Object { $_.state -eq 'READY' } | ForEach-Object { $_.id })
        acceptedMilestones=@($itemArray | Where-Object { $_.state -eq 'ACCEPTED' } | ForEach-Object { $_.id })
        deferredMilestones=@($itemArray | Where-Object { $_.state -eq 'DEFERRED' } | ForEach-Object { $_.id })
        dgaMilestones=@($itemArray | Where-Object { $_.scope -ceq 'DGA' })
        workloadMilestones=@($itemArray | Where-Object { $_.scope -cne 'DGA' })
        milestones=$itemArray
        evidenceRecordCount=@($EvidenceRecords).Count
        referenceSnapshotCount=@($ReferenceSnapshots).Count
        workflowSnapshotCount=@($WorkflowSnapshots).Count
        executionState='DISABLED'
    }
}
Export-ModuleMember -Function Test-EcosystemJsonSchema,Test-EcosystemCampaignObject,Test-EcosystemGfxAdapter,Test-EcosystemEvidenceObject,Get-EcoVerifiedApiSnapshot,Get-EcosystemTopologicalOrder,Get-EcosystemCampaignPlan,ConvertTo-EcosystemCanonicalJson,ConvertFrom-EcosystemJsonBytes,Read-EcosystemJsonFile,Get-EcosystemGitBlobSha1
