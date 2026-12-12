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
    if ($InputObject -is [System.Collections.IDictionary]) { return $InputObject.Contains($Name) }
    return ($null -ne $InputObject.PSObject.Properties[$Name])
}
function Get-EcoProperty {
    param([object]$InputObject, [string]$Name, [object]$Default = $null)
    if (-not (Test-EcoHasProperty $InputObject $Name)) { return $Default }
    if ($InputObject -is [System.Collections.IDictionary]) { return $InputObject[$Name] }
    return $InputObject.PSObject.Properties[$Name].Value
}
function Get-EcoPropertyNames {
    param([object]$InputObject)
    if ($null -eq $InputObject) { return @() }
    if ($InputObject -is [System.Collections.IDictionary]) { return @($InputObject.Keys | ForEach-Object { [string]$_ }) }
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
        $ordered = [ordered]@{}
        foreach ($name in $names) { $ordered[$name] = ConvertTo-EcoCanonicalValue (Get-EcoProperty $Value $name) }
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
function ConvertFrom-EcosystemJsonBytes {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][byte[]]$Bytes,[int]$MaximumBytes=1048576,[string]$Label='JSON input')
    if ($Bytes.Length -gt $MaximumBytes) { throw "$Label exceeds the configured byte limit." }
    if ($Bytes.Length -ge 3 -and $Bytes[0] -eq 0xEF -and $Bytes[1] -eq 0xBB -and $Bytes[2] -eq 0xBF) { throw "$Label must be UTF-8 without a BOM." }
    $utf8 = New-Object System.Text.UTF8Encoding($false, $true)
    try { $text = $utf8.GetString($Bytes) } catch { throw "$Label contains malformed UTF-8: $($_.Exception.Message)" }
    try { return (ConvertFrom-Json -InputObject $text -ErrorAction Stop) } catch { throw "$Label is malformed JSON: $($_.Exception.Message)" }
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
        $items = Get-EcoProperty $SchemaNode 'allOf'
        for ($i = 0; $i -lt @($items).Count; $i++) { Test-EcoSchemaVocabularyNode $items[$i] "$Path/allOf/$i" $Errors }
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
            $seen = @{}
            for ($i = 0; $i -lt $count; $i++) {
                $key = ConvertTo-EcosystemCanonicalJson $Instance[$i]
                if ($seen.ContainsKey($key)) { $null = $Errors.Add("$($Path)[$i]: duplicate array item violates uniqueItems.") } else { $seen[$key] = $true }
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
        $known = @{}
        foreach ($name in (Get-EcoPropertyNames $properties)) {
            $known[$name] = $true
            if (Test-EcoHasProperty $Instance $name) { Test-EcoJsonSchemaNode (Get-EcoProperty $Instance $name) (Get-EcoProperty $properties $name) $RootSchema "$Path/$name" $Errors }
        }
        if (Test-EcoHasProperty $SchemaNode 'additionalProperties') {
            $additional = Get-EcoProperty $SchemaNode 'additionalProperties'
            foreach ($name in (Get-EcoPropertyNames $Instance)) {
                if (-not $known.ContainsKey($name)) {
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
    $byId = @{}; $indegree = @{}; $outgoing = @{}
    foreach ($node in $Nodes) {
        $id = [string]$node.id
        if ([string]::IsNullOrWhiteSpace($id)) { $null = $errors.Add('Milestone ID is empty.'); continue }
        if ($byId.ContainsKey($id)) { $null = $errors.Add("Duplicate milestone ID '$id'."); continue }
        $byId[$id] = $node; $indegree[$id] = 0; $outgoing[$id] = New-Object System.Collections.ArrayList
    }
    foreach ($node in $Nodes) {
        $id = [string]$node.id
        if (-not $byId.ContainsKey($id)) { continue }
        $seenDependencies = @{}
        foreach ($dependencyValue in @($node.dependsOn)) {
            $dependency = [string]$dependencyValue
            if ($seenDependencies.ContainsKey($dependency)) { $null = $errors.Add("Milestone '$id' declares duplicate dependency '$dependency'."); continue }
            $seenDependencies[$dependency] = $true
            if ($dependency -eq $id) { $null = $errors.Add("Milestone '$id' depends on itself."); continue }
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
        [Array]::Sort($readyArray,[System.StringComparer]::Ordinal)
        $next = $readyArray[0]; [void]$ready.Remove($next); $null = $ordered.Add($next)
        $dependents = [string[]]$outgoing[$next].ToArray()
        [Array]::Sort($dependents,[System.StringComparer]::Ordinal)
        foreach ($dependent in $dependents) {
            $indegree[$dependent] = [int]$indegree[$dependent] - 1
            if ($indegree[$dependent] -eq 0) { $null = $ready.Add($dependent) }
        }
    }
    if ($ordered.Count -ne $byId.Count) {
        $remaining = @($indegree.Keys | Where-Object { $indegree[$_] -gt 0 } | Sort-Object -CaseSensitive)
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
            if (@(Get-EcoProperty $milestone 'allowedPaths' @()).Count -eq 0) { $null = $errors.Add("GFX milestone '$(Get-EcoProperty $milestone 'id')' has no preserved allowed-path list.") }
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
        $roundTrip = ConvertFrom-Json -InputObject (ConvertTo-EcosystemCanonicalJson $manifest) -ErrorAction Stop
        if ((ConvertTo-EcosystemCanonicalJson $roundTrip) -cne (ConvertTo-EcosystemCanonicalJson $manifest)) { $null = $errors.Add('GFX source manifest canonical round-trip identity failed.') }
        $roundTripSchema = ConvertFrom-Json -InputObject (ConvertTo-EcosystemCanonicalJson $schema) -ErrorAction Stop
        if ((ConvertTo-EcosystemCanonicalJson $roundTripSchema) -cne (ConvertTo-EcosystemCanonicalJson $schema)) { $null = $errors.Add('GFX source schema canonical round-trip identity failed.') }
        $sourceValidation = Test-EcosystemJsonSchema -Instance $manifest -Schema $schema
        foreach ($sourceError in $sourceValidation.errors) { $null = $errors.Add("GFX source manifest/schema validation: $sourceError") }
    }
    return [pscustomobject][ordered]@{
        valid=($errors.Count -eq 0); errors=@($errors.ToArray()); milestoneIds=@($expectedIds); milestoneCount=$expectedIds.Count
        qualification='STRUCTURAL_SNAPSHOT_AND_CANONICAL_ROUND_TRIP_ONLY'; sourceManifestSchemaValid=($null -ne $sourceValidation -and $sourceValidation.valid); liveSourceReFetch='NOT_RUN'; sourceSchemaStandardsExecution='NOT_RUN'
    }
}
function Test-EcosystemEvidenceObject {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object]$Evidence,
        [Parameter(Mandatory=$true)][string]$ExpectedRepository,
        [Parameter(Mandatory=$true)][int]$ExpectedNumber,
        [Parameter(Mandatory=$true)][string]$ExpectedBaseBranch,
        [Parameter(Mandatory=$true)][string]$ExpectedHeadBranch,
        [Parameter(Mandatory=$true)][string]$ExpectedHeadSha,
        [string]$ExpectedBaseSha='',
        [string[]]$RequiredArtifacts=@(),
        [bool]$RequireIndependentReview=$true,
        [bool]$RequireOwnerAcceptance=$true
    )
    $errors = New-Object System.Collections.ArrayList; $stale = $false
    $workflowState = 'INCONCLUSIVE'
    if ((Get-EcoProperty $Evidence 'schemaVersion') -cne 'sharnou.devagent.ecosystem-pr-evidence/1') { $null = $errors.Add('Unsupported evidence schema version.') }
    if ((Get-EcoProperty $Evidence 'repository') -cne $ExpectedRepository) { $null = $errors.Add('Repository identity mismatch.') }
    if ([int](Get-EcoProperty $Evidence 'number' 0) -ne $ExpectedNumber) { $null = $errors.Add('PR number mismatch.') }
    if ((Get-EcoProperty $Evidence 'state') -cne 'open' -or (Get-EcoProperty $Evidence 'draft') -ne $true -or (Get-EcoProperty $Evidence 'merged') -ne $false) { $null = $errors.Add('Candidate must remain OPEN / DRAFT / UNMERGED.') }
    if ((Get-EcoProperty $Evidence 'baseBranch') -cne $ExpectedBaseBranch) { $null = $errors.Add('PR base branch mismatch.') }
    if ((Get-EcoProperty $Evidence 'headBranch') -cne $ExpectedHeadBranch) { $null = $errors.Add('PR head branch mismatch.') }
    if ($ExpectedBaseSha -ne '' -and (Get-EcoProperty $Evidence 'baseSha') -cne $ExpectedBaseSha) { $null = $errors.Add('PR base commit mismatch.') }
    $refSource = [string](Get-EcoProperty $Evidence 'expectedRefsSource' '')
    $refCaptured = [string](Get-EcoProperty $Evidence 'expectedRefsCapturedAtUtc' '')
    $refDigest = [string](Get-EcoProperty $Evidence 'expectedRefsSha256' '')
    $refUrl = [string](Get-EcoProperty $Evidence 'expectedRefsUrl' '')
    $parsedRefTime = [DateTimeOffset]::MinValue; $parsedRefUrl = $null
    if ($refSource -cne 'GITHUB_PULL_REQUEST_API_SNAPSHOT') { $null = $errors.Add('Expected refs must be identified as an independently retrieved GitHub pull-request API snapshot.') }
    if (-not [DateTimeOffset]::TryParse($refCaptured,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::AssumeUniversal,[ref]$parsedRefTime)) { $null = $errors.Add('Expected-ref snapshot timestamp is missing or invalid.') }
    if ($refDigest -notmatch '^[0-9a-f]{64}\z') { $null = $errors.Add('Expected-ref API response SHA-256 is missing or malformed.') }
    if (-not [Uri]::TryCreate($refUrl,[UriKind]::Absolute,[ref]$parsedRefUrl) -or $parsedRefUrl.Scheme -cne 'https' -or $parsedRefUrl.Host -cne 'api.github.com') { $null = $errors.Add('Expected-ref source URL must be an HTTPS GitHub REST API URL.') }
    $headSha = [string](Get-EcoProperty $Evidence 'headSha' '')
    if ($headSha -notmatch '^[0-9a-f]{40}$') { $null = $errors.Add('PR exact head SHA is missing or malformed.'); $stale = $true }
    elseif ($headSha -cne $ExpectedHeadSha) { $null = $errors.Add('PR head SHA is stale or differs from the pinned expected head.'); $stale = $true }
    foreach ($field in @('commitSha','testedHeadSha')) {
        $value = [string](Get-EcoProperty $Evidence $field '')
        if ($value -notmatch '^[0-9a-f]{40}$') { $null = $errors.Add("$field is missing or malformed."); $stale = $true }
        elseif ($value -cne $headSha) { $null = $errors.Add("$field does not match the exact PR head."); $stale = $true }
    }
    $runId = [long](Get-EcoProperty $Evidence 'workflowRunId' 0)
    $runStatus = ([string](Get-EcoProperty $Evidence 'workflowStatus' '')).ToLowerInvariant()
    $runConclusion = ([string](Get-EcoProperty $Evidence 'workflowConclusion' '')).ToLowerInvariant()
    if ($runId -le 0) { $workflowState = 'NOT_RUN'; $null = $errors.Add('Exact-head workflow run has not been captured.') }
    elseif (@('queued','requested','waiting','in_progress','pending') -contains $runStatus) { $workflowState = 'IN_PROGRESS'; $null = $errors.Add('Exact-head workflow is still running and cannot qualify.') }
    elseif ($runStatus -eq 'completed' -and $runConclusion -eq 'success') { $workflowState = 'SUCCESS' }
    elseif ($runStatus -eq 'completed' -and @('failure','cancelled','timed_out','action_required','startup_failure','stale') -contains $runConclusion) { $workflowState = 'BLOCKED'; $null = $errors.Add('Exact-head workflow completed without success.') }
    else { $workflowState = 'INCONCLUSIVE'; $null = $errors.Add('Workflow status/conclusion is missing or not a recognized completed result.') }
    $totals = Get-EcoProperty $Evidence 'testTotals'
    $passed = [int](Get-EcoProperty $totals 'passed' -1); $failed = [int](Get-EcoProperty $totals 'failed' -1)
    $skipped = [int](Get-EcoProperty $totals 'skipped' -1); $total = [int](Get-EcoProperty $totals 'total' -1)
    if ($passed -le 0 -or $failed -ne 0 -or $skipped -ne 0 -or $total -ne ($passed + $failed + $skipped)) { $null = $errors.Add('Test totals are missing, inconsistent, failed, or include skipped assertions.') }
    $artifacts = @(Get-EcoProperty $Evidence 'artifacts' @())
    foreach ($requiredName in $RequiredArtifacts) {
        $matches = @($artifacts | Where-Object { (Get-EcoProperty $_ 'name') -ceq $requiredName })
        if ($matches.Count -eq 0) { $null = $errors.Add("Required artifact '$requiredName' is missing."); continue }
        $artifact = $matches[0]
        if ((Get-EcoProperty $artifact 'downloadState') -cne 'DOWNLOADED') { $null = $errors.Add("Required artifact '$requiredName' was not downloaded.") }
        $digest = [string](Get-EcoProperty $artifact 'sha256' ''); $verified = [string](Get-EcoProperty $artifact 'verifiedSha256' '')
        if ($digest -notmatch '^[0-9a-f]{64}$' -or $verified -notmatch '^[0-9a-f]{64}$' -or $digest -cne $verified) { $null = $errors.Add("Required artifact '$requiredName' has a missing, malformed, or mismatched SHA-256 digest.") }
    }
    if ($RequireIndependentReview) {
        $review = Get-EcoProperty $Evidence 'independentReview'
        if ((Get-EcoProperty $review 'status') -cne 'PASS' -or (Get-EcoProperty $review 'reviewedHeadSha') -cne $headSha) { $null = $errors.Add('Independent review is absent, non-passing, or bound to another head.') }
        $reviewDigest = [string](Get-EcoProperty $review 'reportSha256' ''); $verifiedReviewDigest = [string](Get-EcoProperty $review 'verifiedReportSha256' '')
        if ($reviewDigest -notmatch '^[0-9a-f]{64}$' -or $verifiedReviewDigest -cne $reviewDigest) { $null = $errors.Add('Independent review report digest is missing or mismatched.') }
    }
    $ownerAcceptancePending = $false
    if ($RequireOwnerAcceptance) {
        $acceptance = Get-EcoProperty $Evidence 'ownerAcceptance'
        if ((Get-EcoProperty $acceptance 'status') -cne 'RECORDED' -or (Get-EcoProperty $acceptance 'acceptedHeadSha') -cne $headSha) {
            $ownerAcceptancePending = $true
        } else {
            $sourceUrl = [string](Get-EcoProperty $acceptance 'sourceRecordUrl' ''); $parsedUrl = $null
            if (-not [Uri]::TryCreate($sourceUrl,[UriKind]::Absolute,[ref]$parsedUrl) -or $parsedUrl.Scheme -cne 'https' -or $parsedUrl.Host -cne 'github.com') { $null = $errors.Add('Recorded owner acceptance must reference an HTTPS GitHub record.') }
        }
    }
    $status = 'ACCEPTED'
    if ($stale) { $status = 'STALE' }
    elseif (@('NOT_RUN','IN_PROGRESS','INCONCLUSIVE','BLOCKED') -contains $workflowState) { $status = $workflowState }
    elseif ($errors.Count -gt 0) { $status = 'BLOCKED' }
    elseif ($ownerAcceptancePending -or -not $RequireOwnerAcceptance) { $status = 'OWNER_REVIEW' }
    return [pscustomobject][ordered]@{
        valid=($errors.Count -eq 0); status=$status; errors=@($errors.ToArray()); repository=$ExpectedRepository; number=$ExpectedNumber
        exactHeadSha=$headSha; workflowRunId=$runId; workflowState=$workflowState; expectedRefsSource=$refSource; expectedRefsCapturedAtUtc=$refCaptured; passed=$passed; failed=$failed; skipped=$skipped; artifactCount=$artifacts.Count
        independentReviewRequired=$RequireIndependentReview; ownerAcceptanceRequired=$RequireOwnerAcceptance; ownerAcceptancePending=$ownerAcceptancePending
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
    param([Parameter(Mandatory=$true)][object]$Campaign,[Parameter(Mandatory=$true)][object]$Validation,[object[]]$EvidenceRecords=@())
    if (-not $Validation.valid) { throw 'Cannot plan an invalid ecosystem campaign.' }
    $accepted = @{}; $items = New-Object System.Collections.ArrayList; $milestones = @(Get-EcoProperty $Campaign 'milestones' @()); $nodes = @{}
    foreach ($milestone in $milestones) { $nodes[[string](Get-EcoProperty $milestone 'id')] = $milestone }
    foreach ($id in $Validation.topologicalOrder) {
        if (-not $nodes.ContainsKey($id)) { continue }
        $milestone = $nodes[$id]; $dependenciesAccepted = $true
        foreach ($dep in @(Get-EcoProperty $milestone 'dependsOn' @())) {
            if (-not $accepted.ContainsKey([string]$dep) -or -not $accepted[[string]$dep]) { $dependenciesAccepted = $false }
        }
        $state = 'NOT_RUN'; $reasons = New-Object System.Collections.ArrayList
        if (-not $dependenciesAccepted) {
            $state = 'DEFERRED'; $null = $reasons.Add('One or more predecessor milestones lack qualified exact-head acceptance evidence.')
        } else {
            $candidate = $null; $hasQualifyingPullRequestRecord = $false
            foreach ($record in @(Get-EcoProperty $milestone 'records' @())) {
                if ((Get-EcoProperty $record 'kind') -ne 'pull_request' -or (Test-EcoHasProperty $record 'role')) { continue }
                $hasQualifyingPullRequestRecord = $true
                $candidate = @($EvidenceRecords | Where-Object {
                    (Get-EcoProperty $_ 'repository') -ceq (Get-EcoProperty $record 'repository') -and
                    [int](Get-EcoProperty $_ 'number' 0) -eq [int](Get-EcoProperty $record 'number' 0)
                } | Select-Object -First 1)
                if ($candidate.Count -gt 0) { $candidate = $candidate[0]; break }
                $candidate = $null
            }
            if ($null -ne $candidate) {
                $check = Test-EcosystemEvidenceObject -Evidence $candidate -ExpectedRepository ([string](Get-EcoProperty $candidate 'repository')) -ExpectedNumber ([int](Get-EcoProperty $candidate 'number')) -ExpectedBaseBranch ([string](Get-EcoProperty $candidate 'expectedBaseBranch')) -ExpectedHeadBranch ([string](Get-EcoProperty $candidate 'expectedHeadBranch')) -ExpectedHeadSha ([string](Get-EcoProperty $candidate 'expectedHeadSha')) -ExpectedBaseSha ([string](Get-EcoProperty $candidate 'expectedBaseSha' '')) -RequiredArtifacts @((Get-EcoProperty $candidate 'requiredArtifacts' @())) -RequireIndependentReview $true -RequireOwnerAcceptance $true
                $state = $check.status; foreach ($message in $check.errors) { $null = $reasons.Add([string]$message) }
            } elseif ($hasQualifyingPullRequestRecord) {
                $state = 'NOT_RUN'; $null = $reasons.Add('A candidate PR is referenced, but no independently retrieved evidence snapshot is supplied.')
            } else {
                $state = 'READY'; $null = $reasons.Add('Predecessors are evidence-qualified; no implementation candidate is recorded yet.')
            }
        }
        $accepted[$id] = ($state -eq 'ACCEPTED')
        $null = $items.Add([pscustomobject][ordered]@{
            id=$id; title=[string](Get-EcoProperty $milestone 'title'); declaredStatus=[string](Get-EcoProperty $milestone 'status')
            state=$state; dependencies=@(Get-EcoProperty $milestone 'dependsOn' @()); reasons=@($reasons.ToArray())
        })
    }
    return [pscustomobject][ordered]@{
        schemaVersion='sharnou.devagent.ecosystem-plan/1'; campaignId=[string](Get-EcoProperty $Campaign 'campaignId')
        campaignState='DECLARATIVE_PLANNING_AND_EVIDENCE_VALIDATION'; topologicalOrder=@($Validation.topologicalOrder)
        readyMilestones=@($items | Where-Object { $_.state -eq 'READY' } | ForEach-Object { $_.id })
        acceptedMilestones=@($items | Where-Object { $_.state -eq 'ACCEPTED' } | ForEach-Object { $_.id })
        deferredMilestones=@($items | Where-Object { $_.state -eq 'DEFERRED' } | ForEach-Object { $_.id })
        milestones=@($items.ToArray()); executionState='DISABLED'
    }
}
Export-ModuleMember -Function Test-EcosystemJsonSchema,Test-EcosystemCampaignObject,Test-EcosystemGfxAdapter,Test-EcosystemEvidenceObject,Get-EcosystemTopologicalOrder,Get-EcosystemCampaignPlan,ConvertTo-EcosystemCanonicalJson,ConvertFrom-EcosystemJsonBytes,Read-EcosystemJsonFile,Get-EcosystemGitBlobSha1
) { $null = $errors.Add('Expected-ref API response SHA-256 is missing or malformed.') }
    if (-not [Uri]::TryCreate($refUrl,[UriKind]::Absolute,[ref]$parsedRefUrl) -or $parsedRefUrl.Scheme -cne 'https' -or $parsedRefUrl.Host -cne 'api.github.com') { $null = $errors.Add('Expected-ref source URL must be an HTTPS GitHub REST API URL.') }
    $headSha = [string](Get-EcoProperty $Evidence 'headSha' '')
    if ($headSha -notmatch '^[0-9a-f]{40}$') { $null = $errors.Add('PR exact head SHA is missing or malformed.'); $stale = $true }
    elseif ($headSha -cne $ExpectedHeadSha) { $null = $errors.Add('PR head SHA is stale or differs from the pinned expected head.'); $stale = $true }
    foreach ($field in @('commitSha','testedHeadSha')) {
        $value = [string](Get-EcoProperty $Evidence $field '')
        if ($value -notmatch '^[0-9a-f]{40}$') { $null = $errors.Add("$field is missing or malformed."); $stale = $true }
        elseif ($value -cne $headSha) { $null = $errors.Add("$field does not match the exact PR head."); $stale = $true }
    }
    $runId = [long](Get-EcoProperty $Evidence 'workflowRunId' 0)
    if ($runId -le 0 -or (Get-EcoProperty $Evidence 'workflowConclusion') -cne 'success') { $null = $errors.Add('Successful exact-head workflow run evidence is missing.') }
    $totals = Get-EcoProperty $Evidence 'testTotals'
    $passed = [int](Get-EcoProperty $totals 'passed' -1); $failed = [int](Get-EcoProperty $totals 'failed' -1)
    $skipped = [int](Get-EcoProperty $totals 'skipped' -1); $total = [int](Get-EcoProperty $totals 'total' -1)
    if ($passed -le 0 -or $failed -ne 0 -or $skipped -ne 0 -or $total -ne ($passed + $failed + $skipped)) { $null = $errors.Add('Test totals are missing, inconsistent, failed, or include skipped assertions.') }
    $artifacts = @(Get-EcoProperty $Evidence 'artifacts' @())
    foreach ($requiredName in $RequiredArtifacts) {
        $matches = @($artifacts | Where-Object { (Get-EcoProperty $_ 'name') -ceq $requiredName })
        if ($matches.Count -eq 0) { $null = $errors.Add("Required artifact '$requiredName' is missing."); continue }
        $artifact = $matches[0]
        if ((Get-EcoProperty $artifact 'downloadState') -cne 'DOWNLOADED') { $null = $errors.Add("Required artifact '$requiredName' was not downloaded.") }
        $digest = [string](Get-EcoProperty $artifact 'sha256' ''); $verified = [string](Get-EcoProperty $artifact 'verifiedSha256' '')
        if ($digest -notmatch '^[0-9a-f]{64}$' -or $verified -notmatch '^[0-9a-f]{64}$' -or $digest -cne $verified) { $null = $errors.Add("Required artifact '$requiredName' has a missing, malformed, or mismatched SHA-256 digest.") }
    }
    if ($RequireIndependentReview) {
        $review = Get-EcoProperty $Evidence 'independentReview'
        if ((Get-EcoProperty $review 'status') -cne 'PASS' -or (Get-EcoProperty $review 'reviewedHeadSha') -cne $headSha) { $null = $errors.Add('Independent review is absent, non-passing, or bound to another head.') }
        $reviewDigest = [string](Get-EcoProperty $review 'reportSha256' ''); $verifiedReviewDigest = [string](Get-EcoProperty $review 'verifiedReportSha256' '')
        if ($reviewDigest -notmatch '^[0-9a-f]{64}$' -or $verifiedReviewDigest -cne $reviewDigest) { $null = $errors.Add('Independent review report digest is missing or mismatched.') }
    }
    if ($RequireOwnerAcceptance) {
        $acceptance = Get-EcoProperty $Evidence 'ownerAcceptance'
        if ((Get-EcoProperty $acceptance 'status') -cne 'RECORDED' -or (Get-EcoProperty $acceptance 'acceptedHeadSha') -cne $headSha) { $null = $errors.Add('Explicit owner acceptance for this exact head is absent.') }
        $sourceUrl = [string](Get-EcoProperty $acceptance 'sourceRecordUrl' ''); $parsedUrl = $null
        if (-not [Uri]::TryCreate($sourceUrl,[UriKind]::Absolute,[ref]$parsedUrl) -or $parsedUrl.Scheme -cne 'https' -or $parsedUrl.Host -cne 'github.com') { $null = $errors.Add('Owner acceptance must reference an existing HTTPS GitHub record.') }
    }
    $status = 'ACCEPTED'
    if ($stale) { $status = 'STALE' } elseif ($errors.Count -gt 0) { $status = 'BLOCKED' } elseif (-not $RequireOwnerAcceptance) { $status = 'OWNER_REVIEW' }
    return [pscustomobject][ordered]@{
        valid=($errors.Count -eq 0); status=$status; errors=@($errors.ToArray()); repository=$ExpectedRepository; number=$ExpectedNumber
        exactHeadSha=$headSha; workflowRunId=$runId; passed=$passed; failed=$failed; skipped=$skipped; artifactCount=$artifacts.Count
        independentReviewRequired=$RequireIndependentReview; ownerAcceptanceRequired=$RequireOwnerAcceptance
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
    param([Parameter(Mandatory=$true)][object]$Campaign,[Parameter(Mandatory=$true)][object]$Validation,[object[]]$EvidenceRecords=@())
    if (-not $Validation.valid) { throw 'Cannot plan an invalid ecosystem campaign.' }
    $accepted = @{}; $items = New-Object System.Collections.ArrayList; $milestones = @(Get-EcoProperty $Campaign 'milestones' @()); $nodes = @{}
    foreach ($milestone in $milestones) { $nodes[[string](Get-EcoProperty $milestone 'id')] = $milestone }
    foreach ($id in $Validation.topologicalOrder) {
        if (-not $nodes.ContainsKey($id)) { continue }
        $milestone = $nodes[$id]; $dependenciesAccepted = $true
        foreach ($dep in @(Get-EcoProperty $milestone 'dependsOn' @())) {
            if (-not $accepted.ContainsKey([string]$dep) -or -not $accepted[[string]$dep]) { $dependenciesAccepted = $false }
        }
        $state = 'NOT_RUN'; $reasons = New-Object System.Collections.ArrayList
        if (-not $dependenciesAccepted) {
            $state = 'DEFERRED'; $null = $reasons.Add('One or more predecessor milestones lack qualified exact-head acceptance evidence.')
        } else {
            $candidate = $null; $hasQualifyingPullRequestRecord = $false
            foreach ($record in @(Get-EcoProperty $milestone 'records' @())) {
                if ((Get-EcoProperty $record 'kind') -ne 'pull_request' -or (Test-EcoHasProperty $record 'role')) { continue }
                $hasQualifyingPullRequestRecord = $true
                $candidate = @($EvidenceRecords | Where-Object {
                    (Get-EcoProperty $_ 'repository') -ceq (Get-EcoProperty $record 'repository') -and
                    [int](Get-EcoProperty $_ 'number' 0) -eq [int](Get-EcoProperty $record 'number' 0)
                } | Select-Object -First 1)
                if ($candidate.Count -gt 0) { $candidate = $candidate[0]; break }
                $candidate = $null
            }
            if ($null -ne $candidate) {
                $check = Test-EcosystemEvidenceObject -Evidence $candidate -ExpectedRepository ([string](Get-EcoProperty $candidate 'repository')) -ExpectedNumber ([int](Get-EcoProperty $candidate 'number')) -ExpectedBaseBranch ([string](Get-EcoProperty $candidate 'expectedBaseBranch')) -ExpectedHeadBranch ([string](Get-EcoProperty $candidate 'expectedHeadBranch')) -ExpectedHeadSha ([string](Get-EcoProperty $candidate 'expectedHeadSha')) -ExpectedBaseSha ([string](Get-EcoProperty $candidate 'expectedBaseSha' '')) -RequiredArtifacts @((Get-EcoProperty $candidate 'requiredArtifacts' @())) -RequireIndependentReview $true -RequireOwnerAcceptance $true
                $state = $check.status; foreach ($message in $check.errors) { $null = $reasons.Add([string]$message) }
            } elseif ($hasQualifyingPullRequestRecord) {
                $state = 'NOT_RUN'; $null = $reasons.Add('A candidate PR is referenced, but no independently retrieved evidence snapshot is supplied.')
            } else {
                $state = 'READY'; $null = $reasons.Add('Predecessors are evidence-qualified; no implementation candidate is recorded yet.')
            }
        }
        $accepted[$id] = ($state -eq 'ACCEPTED')
        $null = $items.Add([pscustomobject][ordered]@{
            id=$id; title=[string](Get-EcoProperty $milestone 'title'); declaredStatus=[string](Get-EcoProperty $milestone 'status')
            state=$state; dependencies=@(Get-EcoProperty $milestone 'dependsOn' @()); reasons=@($reasons.ToArray())
        })
    }
    return [pscustomobject][ordered]@{
        schemaVersion='sharnou.devagent.ecosystem-plan/1'; campaignId=[string](Get-EcoProperty $Campaign 'campaignId')
        campaignState='DECLARATIVE_PLANNING_AND_EVIDENCE_VALIDATION'; topologicalOrder=@($Validation.topologicalOrder)
        readyMilestones=@($items | Where-Object { $_.state -eq 'READY' } | ForEach-Object { $_.id })
        acceptedMilestones=@($items | Where-Object { $_.state -eq 'ACCEPTED' } | ForEach-Object { $_.id })
        deferredMilestones=@($items | Where-Object { $_.state -eq 'DEFERRED' } | ForEach-Object { $_.id })
        milestones=@($items.ToArray()); executionState='DISABLED'
    }
}
Export-ModuleMember -Function Test-EcosystemJsonSchema,Test-EcosystemCampaignObject,Test-EcosystemGfxAdapter,Test-EcosystemEvidenceObject,Get-EcosystemTopologicalOrder,Get-EcosystemCampaignPlan,ConvertTo-EcosystemCanonicalJson,ConvertFrom-EcosystemJsonBytes,Read-EcosystemJsonFile,Get-EcosystemGitBlobSha1
) { $null = $errors.Add('Expected-ref API response SHA-256 is missing or malformed.') }
    if (-not [Uri]::TryCreate($refUrl,[UriKind]::Absolute,[ref]$parsedRefUrl) -or $parsedRefUrl.Scheme -cne 'https' -or $parsedRefUrl.Host -cne 'api.github.com') { $null = $errors.Add('Expected-ref source URL must be an HTTPS GitHub REST API URL.') }
    $headSha = [string](Get-EcoProperty $Evidence 'headSha' '')
    if ($headSha -notmatch '^[0-9a-f]{40}$') { $null = $errors.Add('PR exact head SHA is missing or malformed.'); $stale = $true }
    elseif ($headSha -cne $ExpectedHeadSha) { $null = $errors.Add('PR head SHA is stale or differs from the pinned expected head.'); $stale = $true }
    foreach ($field in @('commitSha','testedHeadSha')) {
        $value = [string](Get-EcoProperty $Evidence $field '')
        if ($value -notmatch '^[0-9a-f]{40}$') { $null = $errors.Add("$field is missing or malformed."); $stale = $true }
        elseif ($value -cne $headSha) { $null = $errors.Add("$field does not match the exact PR head."); $stale = $true }
    }
    $runId = [long](Get-EcoProperty $Evidence 'workflowRunId' 0)
    $runStatus = ([string](Get-EcoProperty $Evidence 'workflowStatus' '')).ToLowerInvariant()
    $runConclusion = ([string](Get-EcoProperty $Evidence 'workflowConclusion' '')).ToLowerInvariant()
    if ($runId -le 0) { $workflowState = 'NOT_RUN'; $null = $errors.Add('Exact-head workflow run has not been captured.') }
    elseif (@('queued','requested','waiting','in_progress','pending') -contains $runStatus) { $workflowState = 'IN_PROGRESS'; $null = $errors.Add('Exact-head workflow is still running and cannot qualify.') }
    elseif ($runStatus -eq 'completed' -and $runConclusion -eq 'success') { $workflowState = 'SUCCESS' }
    elseif ($runStatus -eq 'completed' -and @('failure','cancelled','timed_out','action_required','startup_failure','stale') -contains $runConclusion) { $workflowState = 'BLOCKED'; $null = $errors.Add('Exact-head workflow completed without success.') }
    else { $workflowState = 'INCONCLUSIVE'; $null = $errors.Add('Workflow status/conclusion is missing or not a recognized completed result.') }
    $totals = Get-EcoProperty $Evidence 'testTotals'
    $passed = [int](Get-EcoProperty $totals 'passed' -1); $failed = [int](Get-EcoProperty $totals 'failed' -1)
    $skipped = [int](Get-EcoProperty $totals 'skipped' -1); $total = [int](Get-EcoProperty $totals 'total' -1)
    if ($passed -le 0 -or $failed -ne 0 -or $skipped -ne 0 -or $total -ne ($passed + $failed + $skipped)) { $null = $errors.Add('Test totals are missing, inconsistent, failed, or include skipped assertions.') }
    $artifacts = @(Get-EcoProperty $Evidence 'artifacts' @())
    foreach ($requiredName in $RequiredArtifacts) {
        $matches = @($artifacts | Where-Object { (Get-EcoProperty $_ 'name') -ceq $requiredName })
        if ($matches.Count -eq 0) { $null = $errors.Add("Required artifact '$requiredName' is missing."); continue }
        $artifact = $matches[0]
        if ((Get-EcoProperty $artifact 'downloadState') -cne 'DOWNLOADED') { $null = $errors.Add("Required artifact '$requiredName' was not downloaded.") }
        $digest = [string](Get-EcoProperty $artifact 'sha256' ''); $verified = [string](Get-EcoProperty $artifact 'verifiedSha256' '')
        if ($digest -notmatch '^[0-9a-f]{64}$' -or $verified -notmatch '^[0-9a-f]{64}$' -or $digest -cne $verified) { $null = $errors.Add("Required artifact '$requiredName' has a missing, malformed, or mismatched SHA-256 digest.") }
    }
    if ($RequireIndependentReview) {
        $review = Get-EcoProperty $Evidence 'independentReview'
        if ((Get-EcoProperty $review 'status') -cne 'PASS' -or (Get-EcoProperty $review 'reviewedHeadSha') -cne $headSha) { $null = $errors.Add('Independent review is absent, non-passing, or bound to another head.') }
        $reviewDigest = [string](Get-EcoProperty $review 'reportSha256' ''); $verifiedReviewDigest = [string](Get-EcoProperty $review 'verifiedReportSha256' '')
        if ($reviewDigest -notmatch '^[0-9a-f]{64}$' -or $verifiedReviewDigest -cne $reviewDigest) { $null = $errors.Add('Independent review report digest is missing or mismatched.') }
    }
    $ownerAcceptancePending = $false
    if ($RequireOwnerAcceptance) {
        $acceptance = Get-EcoProperty $Evidence 'ownerAcceptance'
        if ((Get-EcoProperty $acceptance 'status') -cne 'RECORDED' -or (Get-EcoProperty $acceptance 'acceptedHeadSha') -cne $headSha) {
            $ownerAcceptancePending = $true
        } else {
            $sourceUrl = [string](Get-EcoProperty $acceptance 'sourceRecordUrl' ''); $parsedUrl = $null
            if (-not [Uri]::TryCreate($sourceUrl,[UriKind]::Absolute,[ref]$parsedUrl) -or $parsedUrl.Scheme -cne 'https' -or $parsedUrl.Host -cne 'github.com') { $null = $errors.Add('Recorded owner acceptance must reference an HTTPS GitHub record.') }
        }
    }
    $status = 'ACCEPTED'
    if ($stale) { $status = 'STALE' }
    elseif (@('NOT_RUN','IN_PROGRESS','INCONCLUSIVE','BLOCKED') -contains $workflowState) { $status = $workflowState }
    elseif ($errors.Count -gt 0) { $status = 'BLOCKED' }
    elseif ($ownerAcceptancePending -or -not $RequireOwnerAcceptance) { $status = 'OWNER_REVIEW' }
    return [pscustomobject][ordered]@{
        valid=($errors.Count -eq 0); status=$status; errors=@($errors.ToArray()); repository=$ExpectedRepository; number=$ExpectedNumber
        exactHeadSha=$headSha; workflowRunId=$runId; workflowState=$workflowState; expectedRefsSource=$refSource; expectedRefsCapturedAtUtc=$refCaptured; passed=$passed; failed=$failed; skipped=$skipped; artifactCount=$artifacts.Count
        independentReviewRequired=$RequireIndependentReview; ownerAcceptanceRequired=$RequireOwnerAcceptance; ownerAcceptancePending=$ownerAcceptancePending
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
    param([Parameter(Mandatory=$true)][object]$Campaign,[Parameter(Mandatory=$true)][object]$Validation,[object[]]$EvidenceRecords=@())
    if (-not $Validation.valid) { throw 'Cannot plan an invalid ecosystem campaign.' }
    $accepted = @{}; $items = New-Object System.Collections.ArrayList; $milestones = @(Get-EcoProperty $Campaign 'milestones' @()); $nodes = @{}
    foreach ($milestone in $milestones) { $nodes[[string](Get-EcoProperty $milestone 'id')] = $milestone }
    foreach ($id in $Validation.topologicalOrder) {
        if (-not $nodes.ContainsKey($id)) { continue }
        $milestone = $nodes[$id]; $dependenciesAccepted = $true
        foreach ($dep in @(Get-EcoProperty $milestone 'dependsOn' @())) {
            if (-not $accepted.ContainsKey([string]$dep) -or -not $accepted[[string]$dep]) { $dependenciesAccepted = $false }
        }
        $state = 'NOT_RUN'; $reasons = New-Object System.Collections.ArrayList
        if (-not $dependenciesAccepted) {
            $state = 'DEFERRED'; $null = $reasons.Add('One or more predecessor milestones lack qualified exact-head acceptance evidence.')
        } else {
            $candidate = $null; $hasQualifyingPullRequestRecord = $false
            foreach ($record in @(Get-EcoProperty $milestone 'records' @())) {
                if ((Get-EcoProperty $record 'kind') -ne 'pull_request' -or (Test-EcoHasProperty $record 'role')) { continue }
                $hasQualifyingPullRequestRecord = $true
                $candidate = @($EvidenceRecords | Where-Object {
                    (Get-EcoProperty $_ 'repository') -ceq (Get-EcoProperty $record 'repository') -and
                    [int](Get-EcoProperty $_ 'number' 0) -eq [int](Get-EcoProperty $record 'number' 0)
                } | Select-Object -First 1)
                if ($candidate.Count -gt 0) { $candidate = $candidate[0]; break }
                $candidate = $null
            }
            if ($null -ne $candidate) {
                $check = Test-EcosystemEvidenceObject -Evidence $candidate -ExpectedRepository ([string](Get-EcoProperty $candidate 'repository')) -ExpectedNumber ([int](Get-EcoProperty $candidate 'number')) -ExpectedBaseBranch ([string](Get-EcoProperty $candidate 'expectedBaseBranch')) -ExpectedHeadBranch ([string](Get-EcoProperty $candidate 'expectedHeadBranch')) -ExpectedHeadSha ([string](Get-EcoProperty $candidate 'expectedHeadSha')) -ExpectedBaseSha ([string](Get-EcoProperty $candidate 'expectedBaseSha' '')) -RequiredArtifacts @((Get-EcoProperty $candidate 'requiredArtifacts' @())) -RequireIndependentReview $true -RequireOwnerAcceptance $true
                $state = $check.status; foreach ($message in $check.errors) { $null = $reasons.Add([string]$message) }
            } elseif ($hasQualifyingPullRequestRecord) {
                $state = 'NOT_RUN'; $null = $reasons.Add('A candidate PR is referenced, but no independently retrieved evidence snapshot is supplied.')
            } else {
                $state = 'READY'; $null = $reasons.Add('Predecessors are evidence-qualified; no implementation candidate is recorded yet.')
            }
        }
        $accepted[$id] = ($state -eq 'ACCEPTED')
        $null = $items.Add([pscustomobject][ordered]@{
            id=$id; title=[string](Get-EcoProperty $milestone 'title'); declaredStatus=[string](Get-EcoProperty $milestone 'status')
            state=$state; dependencies=@(Get-EcoProperty $milestone 'dependsOn' @()); reasons=@($reasons.ToArray())
        })
    }
    return [pscustomobject][ordered]@{
        schemaVersion='sharnou.devagent.ecosystem-plan/1'; campaignId=[string](Get-EcoProperty $Campaign 'campaignId')
        campaignState='DECLARATIVE_PLANNING_AND_EVIDENCE_VALIDATION'; topologicalOrder=@($Validation.topologicalOrder)
        readyMilestones=@($items | Where-Object { $_.state -eq 'READY' } | ForEach-Object { $_.id })
        acceptedMilestones=@($items | Where-Object { $_.state -eq 'ACCEPTED' } | ForEach-Object { $_.id })
        deferredMilestones=@($items | Where-Object { $_.state -eq 'DEFERRED' } | ForEach-Object { $_.id })
        milestones=@($items.ToArray()); executionState='DISABLED'
    }
}
Export-ModuleMember -Function Test-EcosystemJsonSchema,Test-EcosystemCampaignObject,Test-EcosystemGfxAdapter,Test-EcosystemEvidenceObject,Get-EcosystemTopologicalOrder,Get-EcosystemCampaignPlan,ConvertTo-EcosystemCanonicalJson,ConvertFrom-EcosystemJsonBytes,Read-EcosystemJsonFile,Get-EcosystemGitBlobSha1
) { $null = $errors.Add('Expected-ref API response SHA-256 is missing or malformed.') }
    if (-not [Uri]::TryCreate($refUrl,[UriKind]::Absolute,[ref]$parsedRefUrl) -or $parsedRefUrl.Scheme -cne 'https' -or $parsedRefUrl.Host -cne 'api.github.com') { $null = $errors.Add('Expected-ref source URL must be an HTTPS GitHub REST API URL.') }
    $headSha = [string](Get-EcoProperty $Evidence 'headSha' '')
    if ($headSha -notmatch '^[0-9a-f]{40}$') { $null = $errors.Add('PR exact head SHA is missing or malformed.'); $stale = $true }
    elseif ($headSha -cne $ExpectedHeadSha) { $null = $errors.Add('PR head SHA is stale or differs from the pinned expected head.'); $stale = $true }
    foreach ($field in @('commitSha','testedHeadSha')) {
        $value = [string](Get-EcoProperty $Evidence $field '')
        if ($value -notmatch '^[0-9a-f]{40}$') { $null = $errors.Add("$field is missing or malformed."); $stale = $true }
        elseif ($value -cne $headSha) { $null = $errors.Add("$field does not match the exact PR head."); $stale = $true }
    }
    $runId = [long](Get-EcoProperty $Evidence 'workflowRunId' 0)
    if ($runId -le 0 -or (Get-EcoProperty $Evidence 'workflowConclusion') -cne 'success') { $null = $errors.Add('Successful exact-head workflow run evidence is missing.') }
    $totals = Get-EcoProperty $Evidence 'testTotals'
    $passed = [int](Get-EcoProperty $totals 'passed' -1); $failed = [int](Get-EcoProperty $totals 'failed' -1)
    $skipped = [int](Get-EcoProperty $totals 'skipped' -1); $total = [int](Get-EcoProperty $totals 'total' -1)
    if ($passed -le 0 -or $failed -ne 0 -or $skipped -ne 0 -or $total -ne ($passed + $failed + $skipped)) { $null = $errors.Add('Test totals are missing, inconsistent, failed, or include skipped assertions.') }
    $artifacts = @(Get-EcoProperty $Evidence 'artifacts' @())
    foreach ($requiredName in $RequiredArtifacts) {
        $matches = @($artifacts | Where-Object { (Get-EcoProperty $_ 'name') -ceq $requiredName })
        if ($matches.Count -eq 0) { $null = $errors.Add("Required artifact '$requiredName' is missing."); continue }
        $artifact = $matches[0]
        if ((Get-EcoProperty $artifact 'downloadState') -cne 'DOWNLOADED') { $null = $errors.Add("Required artifact '$requiredName' was not downloaded.") }
        $digest = [string](Get-EcoProperty $artifact 'sha256' ''); $verified = [string](Get-EcoProperty $artifact 'verifiedSha256' '')
        if ($digest -notmatch '^[0-9a-f]{64}$' -or $verified -notmatch '^[0-9a-f]{64}$' -or $digest -cne $verified) { $null = $errors.Add("Required artifact '$requiredName' has a missing, malformed, or mismatched SHA-256 digest.") }
    }
    if ($RequireIndependentReview) {
        $review = Get-EcoProperty $Evidence 'independentReview'
        if ((Get-EcoProperty $review 'status') -cne 'PASS' -or (Get-EcoProperty $review 'reviewedHeadSha') -cne $headSha) { $null = $errors.Add('Independent review is absent, non-passing, or bound to another head.') }
        $reviewDigest = [string](Get-EcoProperty $review 'reportSha256' ''); $verifiedReviewDigest = [string](Get-EcoProperty $review 'verifiedReportSha256' '')
        if ($reviewDigest -notmatch '^[0-9a-f]{64}$' -or $verifiedReviewDigest -cne $reviewDigest) { $null = $errors.Add('Independent review report digest is missing or mismatched.') }
    }
    if ($RequireOwnerAcceptance) {
        $acceptance = Get-EcoProperty $Evidence 'ownerAcceptance'
        if ((Get-EcoProperty $acceptance 'status') -cne 'RECORDED' -or (Get-EcoProperty $acceptance 'acceptedHeadSha') -cne $headSha) { $null = $errors.Add('Explicit owner acceptance for this exact head is absent.') }
        $sourceUrl = [string](Get-EcoProperty $acceptance 'sourceRecordUrl' ''); $parsedUrl = $null
        if (-not [Uri]::TryCreate($sourceUrl,[UriKind]::Absolute,[ref]$parsedUrl) -or $parsedUrl.Scheme -cne 'https' -or $parsedUrl.Host -cne 'github.com') { $null = $errors.Add('Owner acceptance must reference an existing HTTPS GitHub record.') }
    }
    $status = 'ACCEPTED'
    if ($stale) { $status = 'STALE' } elseif ($errors.Count -gt 0) { $status = 'BLOCKED' } elseif (-not $RequireOwnerAcceptance) { $status = 'OWNER_REVIEW' }
    return [pscustomobject][ordered]@{
        valid=($errors.Count -eq 0); status=$status; errors=@($errors.ToArray()); repository=$ExpectedRepository; number=$ExpectedNumber
        exactHeadSha=$headSha; workflowRunId=$runId; passed=$passed; failed=$failed; skipped=$skipped; artifactCount=$artifacts.Count
        independentReviewRequired=$RequireIndependentReview; ownerAcceptanceRequired=$RequireOwnerAcceptance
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
    param([Parameter(Mandatory=$true)][object]$Campaign,[Parameter(Mandatory=$true)][object]$Validation,[object[]]$EvidenceRecords=@())
    if (-not $Validation.valid) { throw 'Cannot plan an invalid ecosystem campaign.' }
    $accepted = @{}; $items = New-Object System.Collections.ArrayList; $milestones = @(Get-EcoProperty $Campaign 'milestones' @()); $nodes = @{}
    foreach ($milestone in $milestones) { $nodes[[string](Get-EcoProperty $milestone 'id')] = $milestone }
    foreach ($id in $Validation.topologicalOrder) {
        if (-not $nodes.ContainsKey($id)) { continue }
        $milestone = $nodes[$id]; $dependenciesAccepted = $true
        foreach ($dep in @(Get-EcoProperty $milestone 'dependsOn' @())) {
            if (-not $accepted.ContainsKey([string]$dep) -or -not $accepted[[string]$dep]) { $dependenciesAccepted = $false }
        }
        $state = 'NOT_RUN'; $reasons = New-Object System.Collections.ArrayList
        if (-not $dependenciesAccepted) {
            $state = 'DEFERRED'; $null = $reasons.Add('One or more predecessor milestones lack qualified exact-head acceptance evidence.')
        } else {
            $candidate = $null; $hasQualifyingPullRequestRecord = $false
            foreach ($record in @(Get-EcoProperty $milestone 'records' @())) {
                if ((Get-EcoProperty $record 'kind') -ne 'pull_request' -or (Test-EcoHasProperty $record 'role')) { continue }
                $hasQualifyingPullRequestRecord = $true
                $candidate = @($EvidenceRecords | Where-Object {
                    (Get-EcoProperty $_ 'repository') -ceq (Get-EcoProperty $record 'repository') -and
                    [int](Get-EcoProperty $_ 'number' 0) -eq [int](Get-EcoProperty $record 'number' 0)
                } | Select-Object -First 1)
                if ($candidate.Count -gt 0) { $candidate = $candidate[0]; break }
                $candidate = $null
            }
            if ($null -ne $candidate) {
                $check = Test-EcosystemEvidenceObject -Evidence $candidate -ExpectedRepository ([string](Get-EcoProperty $candidate 'repository')) -ExpectedNumber ([int](Get-EcoProperty $candidate 'number')) -ExpectedBaseBranch ([string](Get-EcoProperty $candidate 'expectedBaseBranch')) -ExpectedHeadBranch ([string](Get-EcoProperty $candidate 'expectedHeadBranch')) -ExpectedHeadSha ([string](Get-EcoProperty $candidate 'expectedHeadSha')) -ExpectedBaseSha ([string](Get-EcoProperty $candidate 'expectedBaseSha' '')) -RequiredArtifacts @((Get-EcoProperty $candidate 'requiredArtifacts' @())) -RequireIndependentReview $true -RequireOwnerAcceptance $true
                $state = $check.status; foreach ($message in $check.errors) { $null = $reasons.Add([string]$message) }
            } elseif ($hasQualifyingPullRequestRecord) {
                $state = 'NOT_RUN'; $null = $reasons.Add('A candidate PR is referenced, but no independently retrieved evidence snapshot is supplied.')
            } else {
                $state = 'READY'; $null = $reasons.Add('Predecessors are evidence-qualified; no implementation candidate is recorded yet.')
            }
        }
        $accepted[$id] = ($state -eq 'ACCEPTED')
        $null = $items.Add([pscustomobject][ordered]@{
            id=$id; title=[string](Get-EcoProperty $milestone 'title'); declaredStatus=[string](Get-EcoProperty $milestone 'status')
            state=$state; dependencies=@(Get-EcoProperty $milestone 'dependsOn' @()); reasons=@($reasons.ToArray())
        })
    }
    return [pscustomobject][ordered]@{
        schemaVersion='sharnou.devagent.ecosystem-plan/1'; campaignId=[string](Get-EcoProperty $Campaign 'campaignId')
        campaignState='DECLARATIVE_PLANNING_AND_EVIDENCE_VALIDATION'; topologicalOrder=@($Validation.topologicalOrder)
        readyMilestones=@($items | Where-Object { $_.state -eq 'READY' } | ForEach-Object { $_.id })
        acceptedMilestones=@($items | Where-Object { $_.state -eq 'ACCEPTED' } | ForEach-Object { $_.id })
        deferredMilestones=@($items | Where-Object { $_.state -eq 'DEFERRED' } | ForEach-Object { $_.id })
        milestones=@($items.ToArray()); executionState='DISABLED'
    }
}
Export-ModuleMember -Function Test-EcosystemJsonSchema,Test-EcosystemCampaignObject,Test-EcosystemGfxAdapter,Test-EcosystemEvidenceObject,Get-EcosystemTopologicalOrder,Get-EcosystemCampaignPlan,ConvertTo-EcosystemCanonicalJson,ConvertFrom-EcosystemJsonBytes,Read-EcosystemJsonFile,Get-EcosystemGitBlobSha1
