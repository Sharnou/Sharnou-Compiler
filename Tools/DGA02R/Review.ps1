[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$script:Claims = New-Object System.Collections.ArrayList
$script:Findings = New-Object System.Collections.ArrayList

function Add-Claim {
    param([string]$Id,[string]$Disposition,[string]$Evidence,[string]$Limit)
    $claim = [pscustomobject][ordered]@{
        id = $Id
        disposition = $Disposition
        evidence = $Evidence
        limitation = $Limit
    }
    [void]$script:Claims.Add($claim)
}
function Add-Finding {
    param([string]$Id,[string]$Severity,[string]$Message)
    $finding = [pscustomobject][ordered]@{
        id = $Id
        severity = $Severity
        message = $Message
    }
    [void]$script:Findings.Add($finding)
}
function Get-ExactProperty {
    param([AllowNull()][object]$Object,[string]$Name,[object]$Default = $null)
    if ($null -eq $Object) { return $Default }
    if ($Object -is [System.Collections.IDictionary]) {
        foreach ($key in $Object.Keys) {
            if ([string]$key -ceq $Name) { return $Object[$key] }
        }
    }
    return $Default
}
function Convert-JsonElement {
    param([System.Text.Json.JsonElement]$Element,[string]$Path = '$')
    switch ($Element.ValueKind.ToString()) {
        'Object' {
            $map = [System.Collections.Specialized.OrderedDictionary]::new([System.StringComparer]::Ordinal)
            $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
            foreach ($property in $Element.EnumerateObject()) {
                $name = [string]$property.Name
                if (-not $seen.Add($name)) {
                    throw ("Duplicate decoded JSON property " + $name + " at " + $Path)
                }
                $childPath = $Path + '/' + $name
                $child = Convert-JsonElement -Element $property.Value -Path $childPath
                $map.Add($name,$child)
            }
            return ,$map
        }
        'Array' {
            $values = New-Object System.Collections.ArrayList
            foreach ($childElement in $Element.EnumerateArray()) {
                $child = Convert-JsonElement -Element $childElement -Path $Path
                [void]$values.Add($child)
            }
            return ,($values.ToArray())
        }
        'String' { return ,$Element.GetString() }
        'Number' {
            [long]$integer = 0
            if ($Element.TryGetInt64([ref]$integer)) { return ,$integer }
            [decimal]$decimal = 0
            if ($Element.TryGetDecimal([ref]$decimal)) { return ,$decimal }
            [double]$floating = 0
            if ($Element.TryGetDouble([ref]$floating)) { return ,$floating }
            throw 'JSON number is outside the supported numeric range.'
        }
        'True' { return ,$true }
        'False' { return ,$false }
        'Null' { return ,$null }
        default { throw 'Unsupported JSON value kind.' }
    }
}
function Read-StrictJsonBytes {
    param([byte[]]$Bytes,[int]$MaximumBytes = 4194304)
    if ($Bytes.Length -gt $MaximumBytes) { throw 'JSON byte limit exceeded.' }
    if ($Bytes.Length -ge 3 -and $Bytes[0] -eq 239 -and $Bytes[1] -eq 187 -and $Bytes[2] -eq 191) {
        throw 'UTF-8 BOM is not permitted.'
    }
    $encoding = [System.Text.UTF8Encoding]::new($false,$true)
    $text = $encoding.GetString($Bytes)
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
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw ("Missing input file: " + $Path) }
    $file = Get-Item -LiteralPath $Path
    if ($file.Length -gt $MaximumBytes) { throw 'JSON file exceeds byte limit.' }
    $bytes = [System.IO.File]::ReadAllBytes($file.FullName)
    return ,(Read-StrictJsonBytes -Bytes $bytes -MaximumBytes $MaximumBytes)
}
function Get-Sha256 {
    param([byte[]]$Bytes)
    $algorithm = [System.Security.Cryptography.SHA256]::Create()
    try {
        return ([Convert]::ToHexString($algorithm.ComputeHash($Bytes))).ToLowerInvariant()
    } finally {
        $algorithm.Dispose()
    }
}
function Get-GitBlobSha1 {
    param([byte[]]$Bytes)
    $header = [System.Text.Encoding]::ASCII.GetBytes('blob ' + $Bytes.Length + [char]0)
    $allBytes = New-Object byte[] ($header.Length + $Bytes.Length)
    [Buffer]::BlockCopy($header,0,$allBytes,0,$header.Length)
    [Buffer]::BlockCopy($Bytes,0,$allBytes,$header.Length,$Bytes.Length)
    $algorithm = [System.Security.Cryptography.SHA1]::Create()
    try {
        return ([Convert]::ToHexString($algorithm.ComputeHash($allBytes))).ToLowerInvariant()
    } finally {
        $algorithm.Dispose()
    }
}
function Invoke-GitReadOnly {
    param([string]$Root,[string[]]$Arguments)
    $output = & git -C $Root @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) { throw 'A fixed read-only Git query failed.' }
    return ([string]::Join([string][char]10,[string[]]@($output))).Trim()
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
            $part = (ConvertTo-Json -InputObject ([string]$key) -Compress) + ':' + (Convert-CanonicalJson $Value[$key])
            [void]$parts.Add($part)
        }
        return '{' + [string]::Join(',', [string[]]@($parts.ToArray())) + '}'
    }
    if (($Value -is [System.Array]) -or ($Value -is [System.Collections.IList])) {
        $parts = New-Object System.Collections.ArrayList
        foreach ($item in $Value) { [void]$parts.Add((Convert-CanonicalJson $item)) }
        return '[' + [string]::Join(',', [string[]]@($parts.ToArray())) + ']'
    }
    if ($Value -is [decimal]) { return $Value.ToString('G29',[Globalization.CultureInfo]::InvariantCulture) }
    if (($Value -is [byte]) -or ($Value -is [int16]) -or ($Value -is [int32]) -or ($Value -is [int64]) -or
        ($Value -is [uint16]) -or ($Value -is [uint32]) -or ($Value -is [uint64])) {
        return [System.Convert]::ToString($Value,[Globalization.CultureInfo]::InvariantCulture)
    }
    if (($Value -is [single]) -or ($Value -is [double])) {
        return ([double]$Value).ToString('R',[Globalization.CultureInfo]::InvariantCulture)
    }
    throw 'Unsupported canonical JSON value type.'
}
function Get-RSchemaKind {
    param([AllowNull()][object]$Value)
    if ($null -eq $Value) { return 'null' }
    if ($Value -is [string]) { return 'string' }
    if ($Value -is [bool]) { return 'boolean' }
    if (($Value -is [System.Array]) -or ($Value -is [System.Collections.IList])) { return 'array' }
    if ($Value -is [System.Collections.IDictionary]) { return 'object' }
    if (($Value -is [byte]) -or ($Value -is [int16]) -or ($Value -is [int32]) -or
        ($Value -is [int64]) -or ($Value -is [uint16]) -or ($Value -is [uint32]) -or ($Value -is [uint64])) { return 'integer' }
    if (($Value -is [single]) -or ($Value -is [double]) -or ($Value -is [decimal])) {
        if ([double]$Value -eq [Math]::Truncate([double]$Value)) { return 'integer' }
        return 'number'
    }
    return 'unknown'
}
function Test-RSchemaHasProperty {
    param([AllowNull()][object]$Object,[string]$Name)
    if ($null -eq $Object -or $Object -isnot [System.Collections.IDictionary]) { return $false }
    foreach ($key in $Object.Keys) {
        if ([string]$key -ceq $Name) { return $true }
    }
    return $false
}
function Get-RSchemaPropertyNames {
    param([AllowNull()][object]$Object)
    if ($null -eq $Object -or $Object -isnot [System.Collections.IDictionary]) { return @() }
    return @($Object.Keys | ForEach-Object { [string]$_ })
}
function Add-RSchemaError {
    param([System.Collections.ArrayList]$Errors,[string]$Message)
    [void]$Errors.Add($Message)
}
function Resolve-RSchemaPointer {
    param([object]$Root,[string]$Reference)
    if ([string]::IsNullOrWhiteSpace($Reference) -or -not $Reference.StartsWith('#/',[System.StringComparison]::Ordinal)) {
        throw 'Only local JSON Pointer schema references are supported.'
    }
    $current = $Root
    foreach ($rawPart in ($Reference.Substring(2) -split '/')) {
        $part = $rawPart.Replace('~1','/').Replace('~0','~')
        if (-not (Test-RSchemaHasProperty $current $part)) {
            throw 'Local JSON Pointer does not resolve.'
        }
        $current = Get-ExactProperty $current $part
    }
    return ,$current
}
function Test-RSchemaVocabulary {
    param([object]$Node,[string]$Path,[System.Collections.ArrayList]$Errors)
    if ((Get-RSchemaKind $Node) -ne 'object') {
        Add-RSchemaError $Errors ("Schema node is not an object at " + $Path)
        return
    }
    $supported = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($name in @('$schema','$id','title','description','type','additionalProperties','required','properties','$defs','$ref','const','enum','format','minItems','maxItems','items','minLength','maxLength','pattern','minimum','maximum','uniqueItems','allOf','if','then')) {
        [void]$supported.Add($name)
    }
    foreach ($name in (Get-RSchemaPropertyNames $Node)) {
        if (-not $supported.Contains($name)) {
            Add-RSchemaError $Errors ("Unsupported keyword " + $name + " at " + $Path)
        }
    }
    foreach ($containerName in @('properties','$defs')) {
        if (Test-RSchemaHasProperty $Node $containerName) {
            $container = Get-ExactProperty $Node $containerName
            if ((Get-RSchemaKind $container) -ne 'object') {
                Add-RSchemaError $Errors ("Schema container must be an object at " + $Path)
            } else {
                foreach ($name in (Get-RSchemaPropertyNames $container)) {
                    Test-RSchemaVocabulary (Get-ExactProperty $container $name) ($Path + '/' + $containerName + '/' + $name) $Errors
                }
            }
        }
    }
    foreach ($containerName in @('items','additionalProperties')) {
        if (Test-RSchemaHasProperty $Node $containerName) {
            $child = Get-ExactProperty $Node $containerName
            if ((Get-RSchemaKind $child) -eq 'object') {
                Test-RSchemaVocabulary $child ($Path + '/' + $containerName) $Errors
            }
        }
    }
    if (Test-RSchemaHasProperty $Node 'allOf') {
        $index = 0
        foreach ($child in (Get-ExactProperty $Node 'allOf')) {
            Test-RSchemaVocabulary $child ($Path + '/allOf/' + $index) $Errors
            $index++
        }
    }
    foreach ($containerName in @('if','then')) {
        if (Test-RSchemaHasProperty $Node $containerName) {
            Test-RSchemaVocabulary (Get-ExactProperty $Node $containerName) ($Path + '/' + $containerName) $Errors
        }
    }
}
function Test-RSchemaNode {
    param([AllowNull()][object]$Instance,[object]$Schema,[object]$Root,[string]$Path,[System.Collections.ArrayList]$Errors)
    if ((Get-RSchemaKind $Schema) -ne 'object') {
        Add-RSchemaError $Errors ("Invalid schema node at " + $Path)
        return
    }
    if (Test-RSchemaHasProperty $Schema '$ref') {
        try {
            $target = Resolve-RSchemaPointer $Root ([string](Get-ExactProperty $Schema '$ref'))
            Test-RSchemaNode $Instance $target $Root $Path $Errors
        } catch {
            Add-RSchemaError $Errors $_.Exception.Message
        }
    }
    if (Test-RSchemaHasProperty $Schema 'type') {
        $expectedTypes = @(Get-ExactProperty $Schema 'type')
        $actualKind = Get-RSchemaKind $Instance
        $matched = $false
        foreach ($expected in $expectedTypes) {
            if ([string]$expected -eq 'number') {
                if ($actualKind -eq 'integer' -or $actualKind -eq 'number') { $matched = $true }
            } elseif ([string]$expected -eq $actualKind) {
                $matched = $true
            }
        }
        if (-not $matched) {
            Add-RSchemaError $Errors ("Type mismatch at " + $Path)
            return
        }
    }
    if (Test-RSchemaHasProperty $Schema 'const') {
        $left = Convert-CanonicalJson (Get-ExactProperty $Schema 'const')
        $right = Convert-CanonicalJson $Instance
        if ($left -cne $right) { Add-RSchemaError $Errors ("Const mismatch at " + $Path) }
    }
    if (Test-RSchemaHasProperty $Schema 'enum') {
        $found = $false
        foreach ($candidate in (Get-ExactProperty $Schema 'enum')) {
            if ((Convert-CanonicalJson $candidate) -ceq (Convert-CanonicalJson $Instance)) { $found = $true; break }
        }
        if (-not $found) { Add-RSchemaError $Errors ("Enum mismatch at " + $Path) }
    }

    $kind = Get-RSchemaKind $Instance
    if ($kind -eq 'string') {
        $value = [string]$Instance
        if ((Test-RSchemaHasProperty $Schema 'minLength') -and $value.Length -lt [int](Get-ExactProperty $Schema 'minLength')) {
            Add-RSchemaError $Errors ("minLength violation at " + $Path)
        }
        if ((Test-RSchemaHasProperty $Schema 'maxLength') -and $value.Length -gt [int](Get-ExactProperty $Schema 'maxLength')) {
            Add-RSchemaError $Errors ("maxLength violation at " + $Path)
        }
        if (Test-RSchemaHasProperty $Schema 'pattern') {
            try {
                $regex = [System.Text.RegularExpressions.Regex]::new([string](Get-ExactProperty $Schema 'pattern'),[System.Text.RegularExpressions.RegexOptions]::CultureInvariant,[TimeSpan]::FromMilliseconds(250))
                if (-not $regex.IsMatch($value)) { Add-RSchemaError $Errors ("pattern violation at " + $Path) }
            } catch {
                Add-RSchemaError $Errors ("Invalid or timed-out pattern at " + $Path)
            }
        }
        if (Test-RSchemaHasProperty $Schema 'format') {
            $format = [string](Get-ExactProperty $Schema 'format')
            if ($format -eq 'date') {
                $parsed = [DateTime]::MinValue
                $valid = [DateTime]::TryParseExact($value,'yyyy-MM-dd',[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::None,[ref]$parsed)
                if (-not $valid) { Add-RSchemaError $Errors ("date format violation at " + $Path) }
            } elseif ($format -eq 'uri') {
                $uri = $null
                if (-not [Uri]::TryCreate($value,[UriKind]::Absolute,[ref]$uri)) { Add-RSchemaError $Errors ("uri format violation at " + $Path) }
            } else {
                Add-RSchemaError $Errors ("Unsupported format " + $format + " at " + $Path)
            }
        }
    }
    if ($kind -eq 'integer' -or $kind -eq 'number') {
        $number = [double]$Instance
        if ((Test-RSchemaHasProperty $Schema 'minimum') -and $number -lt [double](Get-ExactProperty $Schema 'minimum')) {
            Add-RSchemaError $Errors ("minimum violation at " + $Path)
        }
        if ((Test-RSchemaHasProperty $Schema 'maximum') -and $number -gt [double](Get-ExactProperty $Schema 'maximum')) {
            Add-RSchemaError $Errors ("maximum violation at " + $Path)
        }
    }
    if ($kind -eq 'array') {
        $count = $Instance.Count
        if ((Test-RSchemaHasProperty $Schema 'minItems') -and $count -lt [int](Get-ExactProperty $Schema 'minItems')) {
            Add-RSchemaError $Errors ("minItems violation at " + $Path)
        }
        if ((Test-RSchemaHasProperty $Schema 'maxItems') -and $count -gt [int](Get-ExactProperty $Schema 'maxItems')) {
            Add-RSchemaError $Errors ("maxItems violation at " + $Path)
        }
        if ((Get-ExactProperty $Schema 'uniqueItems' $false) -eq $true) {
            $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
            foreach ($item in $Instance) {
                $key = Convert-CanonicalJson $item
                if (-not $seen.Add($key)) { Add-RSchemaError $Errors ("uniqueItems violation at " + $Path) }
            }
        }
        if (Test-RSchemaHasProperty $Schema 'items') {
            for ($index = 0; $index -lt $count; $index++) {
                Test-RSchemaNode $Instance[$index] (Get-ExactProperty $Schema 'items') $Root ($Path + '[' + $index + ']') $Errors
            }
        }
    }
    if ($kind -eq 'object') {
        if (Test-RSchemaHasProperty $Schema 'required') {
            foreach ($name in (Get-ExactProperty $Schema 'required')) {
                if (-not (Test-RSchemaHasProperty $Instance ([string]$name))) {
                    Add-RSchemaError $Errors ("required property missing at " + $Path)
                }
            }
        }
        $properties = Get-ExactProperty $Schema 'properties'
        $known = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        foreach ($name in (Get-RSchemaPropertyNames $properties)) {
            [void]$known.Add([string]$name)
            if (Test-RSchemaHasProperty $Instance $name) {
                Test-RSchemaNode (Get-ExactProperty $Instance $name) (Get-ExactProperty $properties $name) $Root ($Path + '/' + $name) $Errors
            }
        }
        if (Test-RSchemaHasProperty $Schema 'additionalProperties') {
            $additional = Get-ExactProperty $Schema 'additionalProperties'
            foreach ($name in (Get-RSchemaPropertyNames $Instance)) {
                if (-not $known.Contains([string]$name)) {
                    if ($additional -is [bool]) {
                        if (-not $additional) { Add-RSchemaError $Errors ("additional property rejected at " + $Path) }
                    } else {
                        Test-RSchemaNode (Get-ExactProperty $Instance $name) $additional $Root ($Path + '/' + $name) $Errors
                    }
                }
            }
        }
    }
    if (Test-RSchemaHasProperty $Schema 'allOf') {
        foreach ($subSchema in (Get-ExactProperty $Schema 'allOf')) {
            Test-RSchemaNode $Instance $subSchema $Root $Path $Errors
        }
    }
    if (Test-RSchemaHasProperty $Schema 'if') {
        $probe = New-Object System.Collections.ArrayList
        Test-RSchemaNode $Instance (Get-ExactProperty $Schema 'if') $Root $Path $probe
        if ($probe.Count -eq 0 -and (Test-RSchemaHasProperty $Schema 'then')) {
            Test-RSchemaNode $Instance (Get-ExactProperty $Schema 'then') $Root $Path $Errors
        }
    }
}
function Test-RIndependentSchema {
    param([AllowNull()][object]$Instance,[object]$Schema)
    $errors = New-Object System.Collections.ArrayList
    Test-RSchemaVocabulary $Schema '
    $tests = New-Object System.Collections.ArrayList
    $jsonDuplicateExact = [string]::new([char[]](123,34,107,34,58,49,44,34,107,34,58,50,125))
    $jsonDuplicateEscaped = [string]::new([char[]](123,34,107,101,121,34,58,49,44,34,92,117,48,48,54,98,101,121,34,58,50,125))
    $jsonComment = [string]::new([char[]](123,34,118,34,58,49,47,42,120,42,47,125))
    $jsonTrailingComma = [string]::new([char[]](123,34,118,34,58,49,44,125))
    $jsonCaseDistinct = [string]::new([char[]](123,34,65,34,58,49,44,34,97,34,58,50,125))
    [void]$tests.Add([pscustomobject]@{ json=$jsonDuplicateExact; reject=$true })
    [void]$tests.Add([pscustomobject]@{ json=$jsonDuplicateEscaped; reject=$true })
    [void]$tests.Add([pscustomobject]@{ json=$jsonComment; reject=$true })
    [void]$tests.Add([pscustomobject]@{ json=$jsonTrailingComma; reject=$true })
    [void]$tests.Add([pscustomobject]@{ json=$jsonCaseDistinct; reject=$false })
    [void]$tests.Add([pscustomobject]@{ json='[]'; reject=$false })
    [void]$tests.Add([pscustomobject]@{ json='[1]'; reject=$false })
    [void]$tests.Add([pscustomobject]@{ json='[1,2,3]'; reject=$false })
    $passed = 0
    $failures = New-Object System.Collections.ArrayList
    foreach ($test in $tests) {
        $rejected = $false
        $value = $null
        try { $value = Read-StrictJsonBytes -Bytes ([System.Text.Encoding]::UTF8.GetBytes($test.json)) }
        catch { $rejected = $true }
        if ($rejected -eq $test.reject) {
            $passed++
        } else {
            [void]$failures.Add('Unexpected strict parser decision.')
        }
        if (-not $rejected -and $test.json -eq '{"A":1,"a":2}') {
            if ($value.Count -ne 2 -or $value['A'] -ne 1 -or $value['a'] -ne 2) {
                [void]$failures.Add('Case-distinct keys were not preserved.')
            }
        }
    }
    foreach ($bytes in @([byte[]](195,40),[byte[]](239,187,191,123,125))) {
        $rejected = $false
        try { $null = Read-StrictJsonBytes -Bytes $bytes } catch { $rejected = $true }
        if ($rejected) { $passed++ } else { [void]$failures.Add('Invalid UTF-8 or BOM was not rejected.') }
    }
    return [pscustomobject]@{ passed=$passed; failed=@($failures.ToArray()); total=$tests.Count + 2 }
}

$inputRoot = [System.IO.Path]::GetFullPath($env:DGA02R_INPUT_ROOT)
$candidateRoot = [System.IO.Path]::GetFullPath($env:DGA02R_CANDIDATE_ROOT)
$gfxRoot = [System.IO.Path]::GetFullPath($env:DGA02R_GFX_ROOT)
$manifestPath = Join-Path $inputRoot 'review-inputs.json'
$manifest = Read-StrictJsonFile -Path $manifestPath -MaximumBytes 1048576
$reviewerPath = $MyInvocation.MyCommand.Path
$reviewerBytes = [System.IO.File]::ReadAllBytes($reviewerPath)
$reviewerSha = Get-Sha256 $reviewerBytes
$reviewerBlob = Get-GitBlobSha1 $reviewerBytes

$targetSha = [string](Get-ExactProperty $manifest 'targetHeadSha' '')
$baseSha = [string](Get-ExactProperty $manifest 'baseSha' '')
$actualHead = Invoke-GitReadOnly -Root $candidateRoot -Arguments @('rev-parse','HEAD')
$mergeBase = Invoke-GitReadOnly -Root $candidateRoot -Arguments @('merge-base',$baseSha,$targetSha)
$changedText = Invoke-GitReadOnly -Root $candidateRoot -Arguments @('diff','--name-only',($baseSha + '...' + $targetSha))
$actualPaths = @($changedText -split [string][char]10 | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
$expectedPaths = @((Get-ExactProperty $manifest 'expectedChangedFiles' @()))
[Array]::Sort($actualPaths,[System.StringComparer]::Ordinal)
[Array]::Sort($expectedPaths,[System.StringComparer]::Ordinal)
$actualPathKey = [string]::Join([string][char]10,[string[]]$actualPaths)
$expectedPathKey = [string]::Join([string][char]10,[string[]]$expectedPaths)
$sourceValid = ($actualHead -ceq $targetSha) -and ($mergeBase -ceq $baseSha) -and
    ($actualPathKey -ceq $expectedPathKey)
$blobResults = New-Object System.Collections.ArrayList
foreach ($record in (Get-ExactProperty $manifest 'sourceBlobs' @())) {
    $path = [string](Get-ExactProperty $record 'path' '')
    $expectedBlob = [string](Get-ExactProperty $record 'gitBlobSha1' '')
    $file = Join-Path $candidateRoot ($path.Replace('/',[System.IO.Path]::DirectorySeparatorChar))
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
        $sourceValid = $false
        Add-Finding 'SRC-MISSING' 'BLOCKER' 'A pinned candidate source file was not found.'
        continue
    }
    $bytes = [System.IO.File]::ReadAllBytes($file)
    $blob = Get-GitBlobSha1 $bytes
    $sha256 = Get-Sha256 $bytes
    $matches = ($blob -ceq $expectedBlob)
    if (-not $matches) { $sourceValid = $false; Add-Finding 'SRC-BLOB' 'BLOCKER' 'A candidate Git blob identity did not match its pinned value.' }
    [void]$blobResults.Add([pscustomobject]@{ path=$path; gitBlobSha1=$blob; sha256=$sha256; byteLength=$bytes.Length; matches=$matches })
}
$sourceDisposition = 'REVISE'
if ($sourceValid -and $blobResults.Count -eq @((Get-ExactProperty $manifest 'sourceBlobs' @())).Count) { $sourceDisposition = 'ACCEPT' }
Add-Claim 'SRC-IDENTITY' $sourceDisposition 'The reviewer reconstructed the target head and source blob identities from raw bytes.' 'The target is fixed to the candidate head in the input manifest.'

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
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($fullPath,[ref]$tokens,[ref]$parseErrors)
    if (@($parseErrors).Count -gt 0) { $syntaxValid = $false; Add-Finding 'PS-SYNTAX' 'BLOCKER' 'A candidate PowerShell file contains syntax errors.' }
    $commands = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] },$true)
    foreach ($command in $commands) {
        $name = $command.GetCommandName()
        if ($null -ne $name -and $forbidden.Contains($name)) { $boundaryValid = $false; Add-Finding 'SEC-CMD' 'BLOCKER' 'A process, network or dynamic execution command was found.' }
    }
    $types = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.TypeExpressionAst] },$true)
    foreach ($type in $types) {
        if ([string]$type.TypeName.FullName -match '(System\.Diagnostics\.Process|System\.Net\.|System\.Runtime\.InteropServices\.Marshal)') {
            $boundaryValid = $false
            Add-Finding 'SEC-TYPE' 'BLOCKER' 'A restricted process or network type reference was found.'
        }
    }
    [void]$astResults.Add([pscustomobject]@{ path=$relative; parseErrorCount=@($parseErrors).Count; commandCount=$commands.Count })
}
$syntaxDisposition = 'REVISE'
if ($syntaxValid) { $syntaxDisposition = 'ACCEPT' }
Add-Claim 'PS-SYNTAX' $syntaxDisposition 'Candidate source was inspected as AST data. It was not imported or executed.' ''
$boundaryDisposition = 'REVISE'
if ($boundaryValid) { $boundaryDisposition = 'ACCEPT' }
Add-Claim 'EXECUTION-BOUNDARY' $boundaryDisposition 'PowerShell command and type ASTs were checked for dangerous process and network entry points.' 'Static analysis does not prove absence of all obfuscated behavior.'

$strictSource = $moduleText.Contains('System.Text.Json.JsonDocument') -and
    $moduleText.Contains('JsonCommentHandling]::Disallow') -and
    $moduleText.Contains('AllowTrailingCommas = $false')
$strictTests = $testText.Contains('reject exact duplicate JSON property names') -and
    $testText.Contains('Unicode escape') -and
    $testText.Contains('case-distinct JSON member names') -and
    $testText.Contains('reject non-standard JSON comments') -and
    $testText.Contains('reject non-standard JSON trailing commas')
$corpus = Test-StrictReaderCorpus
$corpusValid = (@($corpus.failed).Count -eq 0 -and $corpus.passed -eq $corpus.total)
$strictDisposition = 'REVISE'
if ($strictSource -and $strictTests -and $corpusValid) { $strictDisposition = 'ACCEPT' }
Add-Claim 'STRICT-JSON' $strictDisposition ('Independent strict-reader tests passed ' + $corpus.passed + ' of ' + $corpus.total + '.') 'The reviewer parser is separately implemented and does not invoke the candidate parser.'
$schemaCorpus = Test-RSchemaSemanticCorpus
$schemaCorpusValid = (@($schemaCorpus.failed).Count -eq 0 -and $schemaCorpus.passed -eq $schemaCorpus.total)
$schemaDisposition = 'REVISE'
if ($schemaCorpusValid) { $schemaDisposition = 'ACCEPT' }
Add-Claim 'SCHEMA-SUBSET' $schemaDisposition ('Independent semantic corpus passed ' + $schemaCorpus.passed + ' of ' + $schemaCorpus.total + ' schema subset cases.') 'This does not constitute official JSON Schema 2020-12 meta-schema execution or full standards conformance.'

$campaign = Read-StrictJsonFile -Path (Join-Path $candidateRoot 'Projects/DevAgent/EcosystemCampaign.v1.json')
$nodes = New-Object System.Collections.ArrayList
foreach ($item in (Get-ExactProperty $campaign 'milestones' @())) {
    [void]$nodes.Add([pscustomobject]@{ id=[string](Get-ExactProperty $item 'id'); dependencies=@(Get-ExactProperty $item 'dependsOn' @()); scope='DGA' })
}
$adapterCounts = [System.Collections.Generic.Dictionary[string,int]]::new([System.StringComparer]::Ordinal)
foreach ($adapter in (Get-ExactProperty $campaign 'workloadAdapters' @())) {
    $adapterId = [string](Get-ExactProperty $adapter 'adapterId')
    $sourceSnapshot = Get-ExactProperty $adapter 'sourceManifestSnapshot'
    if ($adapterId -ceq 'gfx-campaign-v1' -and $null -ne $sourceSnapshot) {
        $adapterMilestones = @(Get-ExactProperty $sourceSnapshot 'milestones' @())
    } else {
        $adapterMilestones = @(Get-ExactProperty $adapter 'milestones' @())
    }
    $adapterCounts[$adapterId] = $adapterMilestones.Count
    foreach ($item in $adapterMilestones) {
        [void]$nodes.Add([pscustomobject]@{ id=[string](Get-ExactProperty $item 'id'); dependencies=@(Get-ExactProperty $item 'dependsOn' @()); scope=$adapterId })
    }
}
$nodeMap = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
$indegree = [System.Collections.Generic.Dictionary[string,int]]::new([System.StringComparer]::Ordinal)
$outgoing = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
$dagValid = $true
foreach ($node in $nodes) {
    if ([string]::IsNullOrWhiteSpace($node.id) -or $nodeMap.ContainsKey($node.id)) {
        $dagValid = $false
        Add-Finding 'DAG-ID' 'BLOCKER' 'An empty or duplicate global milestone ID was found.'
        continue
    }
    $nodeMap.Add($node.id,$node)
    $indegree.Add($node.id,0)
    $outgoing.Add($node.id,(New-Object System.Collections.ArrayList))
}
foreach ($node in $nodes) {
    if (-not $nodeMap.ContainsKey($node.id)) { continue }
    $seenDependencies = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($dependency in $node.dependencies) {
        if (-not $seenDependencies.Add([string]$dependency) -or [string]$dependency -ceq $node.id -or -not $nodeMap.ContainsKey([string]$dependency)) {
            $dagValid = $false
            Add-Finding 'DAG-EDGE' 'BLOCKER' 'A duplicate, self-referential or dangling dependency was found.'
            continue
        }
        $indegree[$node.id] = $indegree[$node.id] + 1
        [void]$outgoing[[string]$dependency].Add($node.id)
    }
}
$ready = New-Object System.Collections.ArrayList
foreach ($id in $indegree.Keys) { if ($indegree[$id] -eq 0) { [void]$ready.Add($id) } }
$sorted = New-Object System.Collections.ArrayList
while ($ready.Count -gt 0) {
    $values = [string[]]@($ready.ToArray())
    [Array]::Sort($values,[System.StringComparer]::Ordinal)
    $id = $values[0]
    [void]$ready.Remove($id)
    [void]$sorted.Add($id)
    foreach ($child in $outgoing[$id]) {
        $indegree[$child] = $indegree[$child] - 1
        if ($indegree[$child] -eq 0) { [void]$ready.Add($child) }
    }
}
if ($sorted.Count -ne $nodes.Count) { $dagValid = $false; Add-Finding 'DAG-CYCLE' 'BLOCKER' 'The dependency graph contains a cycle.' }
$dgaCount = @($nodes | Where-Object { $_.scope -ceq 'DGA' }).Count
$countsValid = ($nodes.Count -eq 34 -and $dgaCount -eq 11 -and
    $adapterCounts['gfx-campaign-v1'] -eq 11 -and
    $adapterCounts['pixel-art-engine-v1'] -eq 6 -and
    $adapterCounts['hybrid-25d-engine-v1'] -eq 6)
if (-not $countsValid) { $dagValid = $false; Add-Finding 'DAG-COUNTS' 'BLOCKER' 'The retained campaign graph or adapter counts do not match expected values.' }
$dagDisposition = 'REVISE'
if ($dagValid) { $dagDisposition = 'ACCEPT' }
Add-Claim 'DAG-PLAN' $dagDisposition 'The reviewer rebuilt the 34-node multi-workload DAG and sorted it independently.' ''

$gfxAdapter = @((Get-ExactProperty $campaign 'workloadAdapters' @()) | Where-Object { (Get-ExactProperty $_ 'adapterId') -ceq 'gfx-campaign-v1' }) | Select-Object -First 1
$gfxManifestBytes = [System.IO.File]::ReadAllBytes((Join-Path $gfxRoot 'Projects/DevAgent/GfxCampaign.v1.json'))
$gfxSchemaBytes = [System.IO.File]::ReadAllBytes((Join-Path $gfxRoot 'Schemas/DevAgent/GfxCampaign.v1.schema.json'))
$gfxManifest = Read-StrictJsonBytes -Bytes $gfxManifestBytes
$gfxSchema = Read-StrictJsonBytes -Bytes $gfxSchemaBytes
$manifestBlob = Get-GitBlobSha1 $gfxManifestBytes
$schemaBlob = Get-GitBlobSha1 $gfxSchemaBytes
$gfxValid = ((Convert-CanonicalJson $gfxManifest) -ceq (Convert-CanonicalJson (Get-ExactProperty $gfxAdapter 'sourceManifestSnapshot'))) -and
    ((Convert-CanonicalJson $gfxSchema) -ceq (Convert-CanonicalJson (Get-ExactProperty $gfxAdapter 'sourceSchemaSnapshot'))) -and
    ($manifestBlob -ceq [string](Get-ExactProperty $gfxAdapter 'sourceGitBlobSha')) -and
    ($schemaBlob -ceq [string](Get-ExactProperty $gfxAdapter 'sourceSchemaGitBlobSha'))
$gfxDisposition = 'REVISE'
if ($gfxValid) { $gfxDisposition = 'ACCEPT' }
Add-Claim 'GFX-ADAPTER' $gfxDisposition 'Pinned graphics source files were rehashed and compared with embedded adapter snapshots.' 'Live GFX source retrieval was not run.'

$zipName = [string](Get-ExactProperty $manifest 'artifactZipName')
$zipPath = Join-Path $inputRoot $zipName
$zipBytes = [System.IO.File]::ReadAllBytes($zipPath)
$zipSha = Get-Sha256 $zipBytes
$expectedZipSha = [string](Get-ExactProperty $manifest 'artifactSha256')
$zipMatches = ($zipSha -ceq $expectedZipSha)
if (-not $zipMatches) { Add-Finding 'ARTIFACT-HASH' 'BLOCKER' 'The staged artifact ZIP digest differs from its pinned digest.' }
$memory = [System.IO.MemoryStream]::new($zipBytes)
$archive = [System.IO.Compression.ZipArchive]::new($memory,[System.IO.Compression.ZipArchiveMode]::Read,$false)
$memberHashes = New-Object System.Collections.ArrayList
$documents = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
try {
    foreach ($entry in $archive.Entries) {
        $memberMemory = New-Object System.IO.MemoryStream
        $entryStream = $entry.Open()
        try { $entryStream.CopyTo($memberMemory) } finally { $entryStream.Dispose() }
        $memberBytes = $memberMemory.ToArray()
        $memberMemory.Dispose()
        [void]$memberHashes.Add([pscustomobject]@{ name=$entry.FullName; byteLength=$memberBytes.Length; sha256=(Get-Sha256 $memberBytes) })
        if ($entry.FullName.EndsWith('.json',[System.StringComparison]::OrdinalIgnoreCase)) {
            $documents.Add($entry.FullName,(Read-StrictJsonBytes -Bytes $memberBytes))
        }
    }
} finally {
    $archive.Dispose()
    $memory.Dispose()
}
$summaryName = 'DGA-0.2-TestSummary.json'
$evidenceName = 'DGA-0.2-TestEvidenceBundle.json'
$reportName = 'DGA-0.2-CampaignReport.json'
$membersPresent = $documents.ContainsKey($summaryName) -and $documents.ContainsKey($evidenceName) -and $documents.ContainsKey($reportName)
$artifactValid = $false
$summary = $null
$campaignReport = $null
$acceptedCount = -1
if ($membersPresent) {
    $summary = $documents[$summaryName]
    $campaignReport = $documents[$reportName]
    $plan = Get-ExactProperty $campaignReport 'plan'
    $acceptedCount = @(Get-ExactProperty $plan 'acceptedMilestones' @()).Count
    $passed = [int](Get-ExactProperty $summary 'passed' -1)
    $failed = [int](Get-ExactProperty $summary 'failed' -1)
    $total = [int](Get-ExactProperty $summary 'total' -1)
    $artifactValid = $zipMatches -and $passed -gt 0 -and $failed -eq 0 -and $total -eq $passed -and
        ((Get-ExactProperty $summary 'result') -ceq 'PASS') -and
        ((Get-ExactProperty $summary 'candidateHeadSha') -ceq $targetSha) -and
        ((Get-ExactProperty $campaignReport 'valid') -eq $true) -and
        ((Get-ExactProperty $campaignReport 'executionState') -ceq 'DISABLED') -and
        ($acceptedCount -eq 0)
}
if (-not $artifactValid) { Add-Finding 'ARTIFACT-REPORT' 'BLOCKER' 'The test summary or campaign report does not bind to the exact candidate head and disabled execution.' }

$runRecord = Read-StrictJsonFile -Path (Join-Path $inputRoot 'workflow-run.json') -MaximumBytes 1048576
$artifactResponse = Read-StrictJsonFile -Path (Join-Path $inputRoot 'workflow-artifact.json') -MaximumBytes 1048576
$artifactRows = @((Get-ExactProperty $artifactResponse 'artifacts' @()))
$pullRequests = @((Get-ExactProperty $runRecord 'pull_requests' @()))
$artifactRecord = if ($artifactRows.Count -eq 1) { $artifactRows[0] } else { $null }
$pullRequest = if ($pullRequests.Count -eq 1) { $pullRequests[0] } else { $null }
$workflowHead = [string](Get-ExactProperty $runRecord 'head_sha' '')
$prHead = [string](Get-ExactProperty (Get-ExactProperty $pullRequest 'head') 'sha' '')
$prBase = [string](Get-ExactProperty (Get-ExactProperty $pullRequest 'base') 'sha' '')
$artifactWorkflow = Get-ExactProperty $artifactRecord 'workflow_run'
$apiValid = ($workflowHead -ceq $targetSha) -and ($prHead -ceq $targetSha) -and ($prBase -ceq $baseSha) -and
    ((Get-ExactProperty $runRecord 'status') -ceq 'completed') -and
    ((Get-ExactProperty $runRecord 'conclusion') -ceq 'success') -and
    ([long](Get-ExactProperty $runRecord 'id' 0) -eq [long](Get-ExactProperty $manifest 'workflowRunId' 0)) -and
    ([long](Get-ExactProperty $artifactRecord 'id' 0) -eq [long](Get-ExactProperty $manifest 'artifactId' 0)) -and
    ((Get-ExactProperty $artifactRecord 'digest') -ceq ('sha256:' + $zipSha)) -and
    ([long](Get-ExactProperty $artifactWorkflow 'id' 0) -eq [long](Get-ExactProperty $manifest 'workflowRunId' 0)) -and
    ((Get-ExactProperty $artifactWorkflow 'head_sha') -ceq $targetSha)
if (-not $apiValid) { Add-Finding 'API-BINDING' 'BLOCKER' 'The workflow or artifact metadata is not bound to the pinned target.' }
$artifactDisposition = 'REVISE'
if ($artifactValid -and $apiValid) { $artifactDisposition = 'ACCEPT' }
Add-Claim 'WINDOWS-CI-ARTIFACT' $artifactDisposition 'The actual staged artifact ZIP bytes and raw API metadata were checked.' 'Read-only GitHub API snapshots and artifact ZIP bytes were fetched by the isolated reviewer workflow.'

Add-Claim 'JSON-SCHEMA-2020-12-META' 'DEFER' 'The declared JSON Schema subset was statically reviewed.' 'Official JSON Schema 2020-12 meta-schema execution was not run.'
Add-Claim 'LIVE-GFX-RETRIEVAL' 'DEFER' 'Pinned graphics source bytes were compared with embedded snapshots.' 'Live source retrieval was not run.'
Add-Claim 'PRODUCT-RUNTIME-GPU' 'EXCLUDE' 'Product executable and GPU runtime qualification are outside this milestone.' 'This review covers only the campaign validator.'
Add-Claim 'OWNER-DISPOSITION' 'DEFER' 'The reviewer does not create owner acceptance.' 'The baseline and campaign owner dispositions remain separate gates.'

$blockerCount = @($script:Findings | Where-Object { $_.severity -eq 'BLOCKER' }).Count
$reviseCount = @($script:Claims | Where-Object { $_.disposition -eq 'REVISE' }).Count
$deferCount = @($script:Claims | Where-Object { $_.disposition -eq 'DEFER' }).Count
$recommendation = 'ACCEPT'
if ($blockerCount -gt 0 -or $reviseCount -gt 0) { $recommendation = 'REVISE' }
elseif ($deferCount -gt 0) { $recommendation = 'DEFER' }

$testPassedValue = 0
$testFailedValue = -1
$testTotalValue = 0
$candidateHeadValue = ''
$reportValidValue = $false
$executionStateValue = 'UNKNOWN'
$acceptedMilestoneValue = -1
if ($membersPresent) {
    $testPassedValue = [int](Get-ExactProperty $summary 'passed' 0)
    $testFailedValue = [int](Get-ExactProperty $summary 'failed' -1)
    $testTotalValue = [int](Get-ExactProperty $summary 'total' 0)
    $candidateHeadValue = [string](Get-ExactProperty $summary 'candidateHeadSha' '')
    $reportValidValue = [bool](Get-ExactProperty $campaignReport 'valid' $false)
    $executionStateValue = [string](Get-ExactProperty $campaignReport 'executionState' 'UNKNOWN')
    $acceptedMilestoneValue = @((Get-ExactProperty (Get-ExactProperty $campaignReport 'plan') 'acceptedMilestones' @())).Count
}
$review = [pscustomobject][ordered]@{
    schemaVersion='sharnou.dga-0-2r-review/1'
    reviewerImplementation=[pscustomobject][ordered]@{
        id='DGA-0.2R-DETERMINISTIC-AUDITOR'
        version='1.0.0'
        implementation='Separate deterministic PowerShell implementation. No DGA-0.2 source functions are reused.'
        sourceSha256=$reviewerSha
        gitBlobSha1=$reviewerBlob
        runtime=$PSVersionTable.PSVersion.ToString()
        mode='READ_ONLY_NO_CANDIDATE_CODE_EXECUTION'
    }
    target=[pscustomobject][ordered]@{
        repository=[string](Get-ExactProperty $manifest 'repository')
        pullRequest=[int](Get-ExactProperty $manifest 'pullRequest')
        headSha=$actualHead
        baseSha=$baseSha
        mergeBaseSha=$mergeBase
        changedFiles=$actualPaths
        sourceBlobResults=@($blobResults.ToArray())
    }
    windowsEvidence=[pscustomobject][ordered]@{
        workflowRunId=[long](Get-ExactProperty $manifest 'workflowRunId')
        artifactId=[long](Get-ExactProperty $manifest 'artifactId')
        artifactSha256=$zipSha
        digestMatches=$zipMatches
        members=@($memberHashes.ToArray())
        testPassed=$testPassedValue
        testFailed=$testFailedValue
        testTotal=$testTotalValue
        candidateHeadSha=$candidateHeadValue
        reportValid=$reportValidValue
        executionState=$executionStateValue
        acceptedMilestoneCount=$acceptedMilestoneValue
        apiMetadataConsistent=$apiValid
        independentlyDownloadedByReviewer=$true
    }
    independentChecks=[pscustomobject][ordered]@{
        strictJsonCorpus=$corpus
        schemaSubsetCorpus=$schemaCorpus
        parsedCandidateFiles=@($astResults.ToArray())
        campaignNodeCount=$nodes.Count
        dgaNodeCount=$dgaCount
        adapterCounts=$adapterCounts
        topologicalOrder=@($sorted.ToArray())
        gfxManifestGitBlobSha1=$manifestBlob
        gfxSchemaGitBlobSha1=$schemaBlob
    }
    claims=@($script:Claims.ToArray())
    findings=@($script:Findings.ToArray())
    technicalRecommendation=$recommendation
    ownerDisposition='PENDING_NOT_INFERRED'
    executionAuthorization='DISABLED'
    limitations=@(
        'Candidate PowerShell source was inspected as AST data and was never imported or executed.',
        'The isolated reviewer workflow fetched the exact Actions run and artifact through read-only GitHub API access and rehashed the downloaded ZIP bytes.',
        'Official JSON Schema 2020-12 meta-schema execution remains NOT RUN.',
        'Live graphics source retrieval remains NOT RUN.',
        'No owner acceptance or GitHub approval or merge or release or process execution authorization is produced.'
    )
}
$reportPath = [System.IO.Path]::GetFullPath($env:DGA02R_REPORT_PATH)
$reportDirectory = [System.IO.Path]::GetDirectoryName($reportPath)
if (-not (Test-Path -LiteralPath $reportDirectory -PathType Container)) { [void][System.IO.Directory]::CreateDirectory($reportDirectory) }
$reportJson = ConvertTo-Json -InputObject $review -Depth 100 -Compress
$reportBytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($reportJson + [string][char]10)
[System.IO.File]::WriteAllBytes($reportPath,$reportBytes)
$reportSha = Get-Sha256 $reportBytes
[System.IO.File]::WriteAllText($reportPath + '.sha256',$reportSha + '  ' + [System.IO.Path]::GetFileName($reportPath) + [string][char]10,(New-Object System.Text.UTF8Encoding($false)))
Write-Host "DGA-0.2R recommendation: $recommendation"
Write-Host "DGA-0.2R blockers $blockerCount. REVISE claims $reviseCount. DEFER claims $deferCount."
Write-Host "DGA-0.2R report SHA-256: $reportSha"
if ($recommendation -eq 'REVISE') { exit 2 }
exit 0
 $errors
    if ($errors.Count -eq 0) { Test-RSchemaNode $Instance $Schema $Schema '
    $tests = New-Object System.Collections.ArrayList
    $jsonDuplicateExact = [string]::new([char[]](123,34,107,34,58,49,44,34,107,34,58,50,125))
    $jsonDuplicateEscaped = [string]::new([char[]](123,34,107,101,121,34,58,49,44,34,92,117,48,48,54,98,101,121,34,58,50,125))
    $jsonComment = [string]::new([char[]](123,34,118,34,58,49,47,42,120,42,47,125))
    $jsonTrailingComma = [string]::new([char[]](123,34,118,34,58,49,44,125))
    $jsonCaseDistinct = [string]::new([char[]](123,34,65,34,58,49,44,34,97,34,58,50,125))
    [void]$tests.Add([pscustomobject]@{ json=$jsonDuplicateExact; reject=$true })
    [void]$tests.Add([pscustomobject]@{ json=$jsonDuplicateEscaped; reject=$true })
    [void]$tests.Add([pscustomobject]@{ json=$jsonComment; reject=$true })
    [void]$tests.Add([pscustomobject]@{ json=$jsonTrailingComma; reject=$true })
    [void]$tests.Add([pscustomobject]@{ json=$jsonCaseDistinct; reject=$false })
    [void]$tests.Add([pscustomobject]@{ json='[]'; reject=$false })
    [void]$tests.Add([pscustomobject]@{ json='[1]'; reject=$false })
    [void]$tests.Add([pscustomobject]@{ json='[1,2,3]'; reject=$false })
    $passed = 0
    $failures = New-Object System.Collections.ArrayList
    foreach ($test in $tests) {
        $rejected = $false
        $value = $null
        try { $value = Read-StrictJsonBytes -Bytes ([System.Text.Encoding]::UTF8.GetBytes($test.json)) }
        catch { $rejected = $true }
        if ($rejected -eq $test.reject) {
            $passed++
        } else {
            [void]$failures.Add('Unexpected strict parser decision.')
        }
        if (-not $rejected -and $test.json -eq '{"A":1,"a":2}') {
            if ($value.Count -ne 2 -or $value['A'] -ne 1 -or $value['a'] -ne 2) {
                [void]$failures.Add('Case-distinct keys were not preserved.')
            }
        }
    }
    foreach ($bytes in @([byte[]](195,40),[byte[]](239,187,191,123,125))) {
        $rejected = $false
        try { $null = Read-StrictJsonBytes -Bytes $bytes } catch { $rejected = $true }
        if ($rejected) { $passed++ } else { [void]$failures.Add('Invalid UTF-8 or BOM was not rejected.') }
    }
    return [pscustomobject]@{ passed=$passed; failed=@($failures.ToArray()); total=$tests.Count + 2 }
}

$inputRoot = [System.IO.Path]::GetFullPath($env:DGA02R_INPUT_ROOT)
$candidateRoot = [System.IO.Path]::GetFullPath($env:DGA02R_CANDIDATE_ROOT)
$gfxRoot = [System.IO.Path]::GetFullPath($env:DGA02R_GFX_ROOT)
$manifestPath = Join-Path $inputRoot 'review-inputs.json'
$manifest = Read-StrictJsonFile -Path $manifestPath -MaximumBytes 1048576
$reviewerPath = $MyInvocation.MyCommand.Path
$reviewerBytes = [System.IO.File]::ReadAllBytes($reviewerPath)
$reviewerSha = Get-Sha256 $reviewerBytes
$reviewerBlob = Get-GitBlobSha1 $reviewerBytes

$targetSha = [string](Get-ExactProperty $manifest 'targetHeadSha' '')
$baseSha = [string](Get-ExactProperty $manifest 'baseSha' '')
$actualHead = Invoke-GitReadOnly -Root $candidateRoot -Arguments @('rev-parse','HEAD')
$mergeBase = Invoke-GitReadOnly -Root $candidateRoot -Arguments @('merge-base',$baseSha,$targetSha)
$changedText = Invoke-GitReadOnly -Root $candidateRoot -Arguments @('diff','--name-only',($baseSha + '...' + $targetSha))
$actualPaths = @($changedText -split [string][char]10 | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
$expectedPaths = @((Get-ExactProperty $manifest 'expectedChangedFiles' @()))
[Array]::Sort($actualPaths,[System.StringComparer]::Ordinal)
[Array]::Sort($expectedPaths,[System.StringComparer]::Ordinal)
$actualPathKey = [string]::Join([string][char]10,[string[]]$actualPaths)
$expectedPathKey = [string]::Join([string][char]10,[string[]]$expectedPaths)
$sourceValid = ($actualHead -ceq $targetSha) -and ($mergeBase -ceq $baseSha) -and
    ($actualPathKey -ceq $expectedPathKey)
$blobResults = New-Object System.Collections.ArrayList
foreach ($record in (Get-ExactProperty $manifest 'sourceBlobs' @())) {
    $path = [string](Get-ExactProperty $record 'path' '')
    $expectedBlob = [string](Get-ExactProperty $record 'gitBlobSha1' '')
    $file = Join-Path $candidateRoot ($path.Replace('/',[System.IO.Path]::DirectorySeparatorChar))
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
        $sourceValid = $false
        Add-Finding 'SRC-MISSING' 'BLOCKER' 'A pinned candidate source file was not found.'
        continue
    }
    $bytes = [System.IO.File]::ReadAllBytes($file)
    $blob = Get-GitBlobSha1 $bytes
    $sha256 = Get-Sha256 $bytes
    $matches = ($blob -ceq $expectedBlob)
    if (-not $matches) { $sourceValid = $false; Add-Finding 'SRC-BLOB' 'BLOCKER' 'A candidate Git blob identity did not match its pinned value.' }
    [void]$blobResults.Add([pscustomobject]@{ path=$path; gitBlobSha1=$blob; sha256=$sha256; byteLength=$bytes.Length; matches=$matches })
}
$sourceDisposition = 'REVISE'
if ($sourceValid -and $blobResults.Count -eq @((Get-ExactProperty $manifest 'sourceBlobs' @())).Count) { $sourceDisposition = 'ACCEPT' }
Add-Claim 'SRC-IDENTITY' $sourceDisposition 'The reviewer reconstructed the target head and source blob identities from raw bytes.' 'The target is fixed to the candidate head in the input manifest.'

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
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($fullPath,[ref]$tokens,[ref]$parseErrors)
    if (@($parseErrors).Count -gt 0) { $syntaxValid = $false; Add-Finding 'PS-SYNTAX' 'BLOCKER' 'A candidate PowerShell file contains syntax errors.' }
    $commands = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] },$true)
    foreach ($command in $commands) {
        $name = $command.GetCommandName()
        if ($null -ne $name -and $forbidden.Contains($name)) { $boundaryValid = $false; Add-Finding 'SEC-CMD' 'BLOCKER' 'A process, network or dynamic execution command was found.' }
    }
    $types = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.TypeExpressionAst] },$true)
    foreach ($type in $types) {
        if ([string]$type.TypeName.FullName -match '(System\.Diagnostics\.Process|System\.Net\.|System\.Runtime\.InteropServices\.Marshal)') {
            $boundaryValid = $false
            Add-Finding 'SEC-TYPE' 'BLOCKER' 'A restricted process or network type reference was found.'
        }
    }
    [void]$astResults.Add([pscustomobject]@{ path=$relative; parseErrorCount=@($parseErrors).Count; commandCount=$commands.Count })
}
$syntaxDisposition = 'REVISE'
if ($syntaxValid) { $syntaxDisposition = 'ACCEPT' }
Add-Claim 'PS-SYNTAX' $syntaxDisposition 'Candidate source was inspected as AST data. It was not imported or executed.' ''
$boundaryDisposition = 'REVISE'
if ($boundaryValid) { $boundaryDisposition = 'ACCEPT' }
Add-Claim 'EXECUTION-BOUNDARY' $boundaryDisposition 'PowerShell command and type ASTs were checked for dangerous process and network entry points.' 'Static analysis does not prove absence of all obfuscated behavior.'

$strictSource = $moduleText.Contains('System.Text.Json.JsonDocument') -and
    $moduleText.Contains('JsonCommentHandling]::Disallow') -and
    $moduleText.Contains('AllowTrailingCommas = $false')
$strictTests = $testText.Contains('reject exact duplicate JSON property names') -and
    $testText.Contains('Unicode escape') -and
    $testText.Contains('case-distinct JSON member names') -and
    $testText.Contains('reject non-standard JSON comments') -and
    $testText.Contains('reject non-standard JSON trailing commas')
$corpus = Test-StrictReaderCorpus
$corpusValid = (@($corpus.failed).Count -eq 0 -and $corpus.passed -eq $corpus.total)
$strictDisposition = 'REVISE'
if ($strictSource -and $strictTests -and $corpusValid) { $strictDisposition = 'ACCEPT' }
Add-Claim 'STRICT-JSON' $strictDisposition ('Independent strict-reader tests passed ' + $corpus.passed + ' of ' + $corpus.total + '.') 'The reviewer parser is separately implemented and does not invoke the candidate parser.'

$campaign = Read-StrictJsonFile -Path (Join-Path $candidateRoot 'Projects/DevAgent/EcosystemCampaign.v1.json')
$nodes = New-Object System.Collections.ArrayList
foreach ($item in (Get-ExactProperty $campaign 'milestones' @())) {
    [void]$nodes.Add([pscustomobject]@{ id=[string](Get-ExactProperty $item 'id'); dependencies=@(Get-ExactProperty $item 'dependsOn' @()); scope='DGA' })
}
$adapterCounts = [System.Collections.Generic.Dictionary[string,int]]::new([System.StringComparer]::Ordinal)
foreach ($adapter in (Get-ExactProperty $campaign 'workloadAdapters' @())) {
    $adapterId = [string](Get-ExactProperty $adapter 'adapterId')
    $sourceSnapshot = Get-ExactProperty $adapter 'sourceManifestSnapshot'
    if ($adapterId -ceq 'gfx-campaign-v1' -and $null -ne $sourceSnapshot) {
        $adapterMilestones = @(Get-ExactProperty $sourceSnapshot 'milestones' @())
    } else {
        $adapterMilestones = @(Get-ExactProperty $adapter 'milestones' @())
    }
    $adapterCounts[$adapterId] = $adapterMilestones.Count
    foreach ($item in $adapterMilestones) {
        [void]$nodes.Add([pscustomobject]@{ id=[string](Get-ExactProperty $item 'id'); dependencies=@(Get-ExactProperty $item 'dependsOn' @()); scope=$adapterId })
    }
}
$nodeMap = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
$indegree = [System.Collections.Generic.Dictionary[string,int]]::new([System.StringComparer]::Ordinal)
$outgoing = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
$dagValid = $true
foreach ($node in $nodes) {
    if ([string]::IsNullOrWhiteSpace($node.id) -or $nodeMap.ContainsKey($node.id)) {
        $dagValid = $false
        Add-Finding 'DAG-ID' 'BLOCKER' 'An empty or duplicate global milestone ID was found.'
        continue
    }
    $nodeMap.Add($node.id,$node)
    $indegree.Add($node.id,0)
    $outgoing.Add($node.id,(New-Object System.Collections.ArrayList))
}
foreach ($node in $nodes) {
    if (-not $nodeMap.ContainsKey($node.id)) { continue }
    $seenDependencies = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($dependency in $node.dependencies) {
        if (-not $seenDependencies.Add([string]$dependency) -or [string]$dependency -ceq $node.id -or -not $nodeMap.ContainsKey([string]$dependency)) {
            $dagValid = $false
            Add-Finding 'DAG-EDGE' 'BLOCKER' 'A duplicate, self-referential or dangling dependency was found.'
            continue
        }
        $indegree[$node.id] = $indegree[$node.id] + 1
        [void]$outgoing[[string]$dependency].Add($node.id)
    }
}
$ready = New-Object System.Collections.ArrayList
foreach ($id in $indegree.Keys) { if ($indegree[$id] -eq 0) { [void]$ready.Add($id) } }
$sorted = New-Object System.Collections.ArrayList
while ($ready.Count -gt 0) {
    $values = [string[]]@($ready.ToArray())
    [Array]::Sort($values,[System.StringComparer]::Ordinal)
    $id = $values[0]
    [void]$ready.Remove($id)
    [void]$sorted.Add($id)
    foreach ($child in $outgoing[$id]) {
        $indegree[$child] = $indegree[$child] - 1
        if ($indegree[$child] -eq 0) { [void]$ready.Add($child) }
    }
}
if ($sorted.Count -ne $nodes.Count) { $dagValid = $false; Add-Finding 'DAG-CYCLE' 'BLOCKER' 'The dependency graph contains a cycle.' }
$dgaCount = @($nodes | Where-Object { $_.scope -ceq 'DGA' }).Count
$countsValid = ($nodes.Count -eq 34 -and $dgaCount -eq 11 -and
    $adapterCounts['gfx-campaign-v1'] -eq 11 -and
    $adapterCounts['pixel-art-engine-v1'] -eq 6 -and
    $adapterCounts['hybrid-25d-engine-v1'] -eq 6)
if (-not $countsValid) { $dagValid = $false; Add-Finding 'DAG-COUNTS' 'BLOCKER' 'The retained campaign graph or adapter counts do not match expected values.' }
$dagDisposition = 'REVISE'
if ($dagValid) { $dagDisposition = 'ACCEPT' }
Add-Claim 'DAG-PLAN' $dagDisposition 'The reviewer rebuilt the 34-node multi-workload DAG and sorted it independently.' ''

$gfxAdapter = @((Get-ExactProperty $campaign 'workloadAdapters' @()) | Where-Object { (Get-ExactProperty $_ 'adapterId') -ceq 'gfx-campaign-v1' }) | Select-Object -First 1
$gfxManifestBytes = [System.IO.File]::ReadAllBytes((Join-Path $gfxRoot 'Projects/DevAgent/GfxCampaign.v1.json'))
$gfxSchemaBytes = [System.IO.File]::ReadAllBytes((Join-Path $gfxRoot 'Schemas/DevAgent/GfxCampaign.v1.schema.json'))
$gfxManifest = Read-StrictJsonBytes -Bytes $gfxManifestBytes
$gfxSchema = Read-StrictJsonBytes -Bytes $gfxSchemaBytes
$manifestBlob = Get-GitBlobSha1 $gfxManifestBytes
$schemaBlob = Get-GitBlobSha1 $gfxSchemaBytes
$gfxValid = ((Convert-CanonicalJson $gfxManifest) -ceq (Convert-CanonicalJson (Get-ExactProperty $gfxAdapter 'sourceManifestSnapshot'))) -and
    ((Convert-CanonicalJson $gfxSchema) -ceq (Convert-CanonicalJson (Get-ExactProperty $gfxAdapter 'sourceSchemaSnapshot'))) -and
    ($manifestBlob -ceq [string](Get-ExactProperty $gfxAdapter 'sourceGitBlobSha')) -and
    ($schemaBlob -ceq [string](Get-ExactProperty $gfxAdapter 'sourceSchemaGitBlobSha'))
$gfxDisposition = 'REVISE'
if ($gfxValid) { $gfxDisposition = 'ACCEPT' }
Add-Claim 'GFX-ADAPTER' $gfxDisposition 'Pinned graphics source files were rehashed and compared with embedded adapter snapshots.' 'Live GFX source retrieval was not run.'

$zipName = [string](Get-ExactProperty $manifest 'artifactZipName')
$zipPath = Join-Path $inputRoot $zipName
$zipBytes = [System.IO.File]::ReadAllBytes($zipPath)
$zipSha = Get-Sha256 $zipBytes
$expectedZipSha = [string](Get-ExactProperty $manifest 'artifactSha256')
$zipMatches = ($zipSha -ceq $expectedZipSha)
if (-not $zipMatches) { Add-Finding 'ARTIFACT-HASH' 'BLOCKER' 'The staged artifact ZIP digest differs from its pinned digest.' }
$memory = [System.IO.MemoryStream]::new($zipBytes)
$archive = [System.IO.Compression.ZipArchive]::new($memory,[System.IO.Compression.ZipArchiveMode]::Read,$false)
$memberHashes = New-Object System.Collections.ArrayList
$documents = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
try {
    foreach ($entry in $archive.Entries) {
        $memberMemory = New-Object System.IO.MemoryStream
        $entryStream = $entry.Open()
        try { $entryStream.CopyTo($memberMemory) } finally { $entryStream.Dispose() }
        $memberBytes = $memberMemory.ToArray()
        $memberMemory.Dispose()
        [void]$memberHashes.Add([pscustomobject]@{ name=$entry.FullName; byteLength=$memberBytes.Length; sha256=(Get-Sha256 $memberBytes) })
        if ($entry.FullName.EndsWith('.json',[System.StringComparison]::OrdinalIgnoreCase)) {
            $documents.Add($entry.FullName,(Read-StrictJsonBytes -Bytes $memberBytes))
        }
    }
} finally {
    $archive.Dispose()
    $memory.Dispose()
}
$summaryName = 'DGA-0.2-TestSummary.json'
$evidenceName = 'DGA-0.2-TestEvidenceBundle.json'
$reportName = 'DGA-0.2-CampaignReport.json'
$membersPresent = $documents.ContainsKey($summaryName) -and $documents.ContainsKey($evidenceName) -and $documents.ContainsKey($reportName)
$artifactValid = $false
$summary = $null
$campaignReport = $null
$acceptedCount = -1
if ($membersPresent) {
    $summary = $documents[$summaryName]
    $campaignReport = $documents[$reportName]
    $plan = Get-ExactProperty $campaignReport 'plan'
    $acceptedCount = @(Get-ExactProperty $plan 'acceptedMilestones' @()).Count
    $passed = [int](Get-ExactProperty $summary 'passed' -1)
    $failed = [int](Get-ExactProperty $summary 'failed' -1)
    $total = [int](Get-ExactProperty $summary 'total' -1)
    $artifactValid = $zipMatches -and $passed -gt 0 -and $failed -eq 0 -and $total -eq $passed -and
        ((Get-ExactProperty $summary 'result') -ceq 'PASS') -and
        ((Get-ExactProperty $summary 'candidateHeadSha') -ceq $targetSha) -and
        ((Get-ExactProperty $campaignReport 'valid') -eq $true) -and
        ((Get-ExactProperty $campaignReport 'executionState') -ceq 'DISABLED') -and
        ($acceptedCount -eq 0)
}
if (-not $artifactValid) { Add-Finding 'ARTIFACT-REPORT' 'BLOCKER' 'The test summary or campaign report does not bind to the exact candidate head and disabled execution.' }

$runRecord = Read-StrictJsonFile -Path (Join-Path $inputRoot 'workflow-run.json') -MaximumBytes 1048576
$artifactResponse = Read-StrictJsonFile -Path (Join-Path $inputRoot 'workflow-artifact.json') -MaximumBytes 1048576
$artifactRows = @((Get-ExactProperty $artifactResponse 'artifacts' @()))
$pullRequests = @((Get-ExactProperty $runRecord 'pull_requests' @()))
$artifactRecord = if ($artifactRows.Count -eq 1) { $artifactRows[0] } else { $null }
$pullRequest = if ($pullRequests.Count -eq 1) { $pullRequests[0] } else { $null }
$workflowHead = [string](Get-ExactProperty $runRecord 'head_sha' '')
$prHead = [string](Get-ExactProperty (Get-ExactProperty $pullRequest 'head') 'sha' '')
$prBase = [string](Get-ExactProperty (Get-ExactProperty $pullRequest 'base') 'sha' '')
$artifactWorkflow = Get-ExactProperty $artifactRecord 'workflow_run'
$apiValid = ($workflowHead -ceq $targetSha) -and ($prHead -ceq $targetSha) -and ($prBase -ceq $baseSha) -and
    ((Get-ExactProperty $runRecord 'status') -ceq 'completed') -and
    ((Get-ExactProperty $runRecord 'conclusion') -ceq 'success') -and
    ([long](Get-ExactProperty $runRecord 'id' 0) -eq [long](Get-ExactProperty $manifest 'workflowRunId' 0)) -and
    ([long](Get-ExactProperty $artifactRecord 'id' 0) -eq [long](Get-ExactProperty $manifest 'artifactId' 0)) -and
    ((Get-ExactProperty $artifactRecord 'digest') -ceq ('sha256:' + $zipSha)) -and
    ([long](Get-ExactProperty $artifactWorkflow 'id' 0) -eq [long](Get-ExactProperty $manifest 'workflowRunId' 0)) -and
    ((Get-ExactProperty $artifactWorkflow 'head_sha') -ceq $targetSha)
if (-not $apiValid) { Add-Finding 'API-BINDING' 'BLOCKER' 'The workflow or artifact metadata is not bound to the pinned target.' }
$artifactDisposition = 'REVISE'
if ($artifactValid -and $apiValid) { $artifactDisposition = 'ACCEPT' }
Add-Claim 'WINDOWS-CI-ARTIFACT' $artifactDisposition 'The actual staged artifact ZIP bytes and raw API metadata were checked.' 'Read-only GitHub API snapshots and artifact ZIP bytes were fetched by the isolated reviewer workflow.'

Add-Claim 'JSON-SCHEMA-2020-12-META' 'DEFER' 'The declared JSON Schema subset was statically reviewed.' 'Official JSON Schema 2020-12 meta-schema execution was not run.'
Add-Claim 'LIVE-GFX-RETRIEVAL' 'DEFER' 'Pinned graphics source bytes were compared with embedded snapshots.' 'Live source retrieval was not run.'
Add-Claim 'PRODUCT-RUNTIME-GPU' 'EXCLUDE' 'Product executable and GPU runtime qualification are outside this milestone.' 'This review covers only the campaign validator.'
Add-Claim 'OWNER-DISPOSITION' 'DEFER' 'The reviewer does not create owner acceptance.' 'The baseline and campaign owner dispositions remain separate gates.'

$blockerCount = @($script:Findings | Where-Object { $_.severity -eq 'BLOCKER' }).Count
$reviseCount = @($script:Claims | Where-Object { $_.disposition -eq 'REVISE' }).Count
$deferCount = @($script:Claims | Where-Object { $_.disposition -eq 'DEFER' }).Count
$recommendation = 'ACCEPT'
if ($blockerCount -gt 0 -or $reviseCount -gt 0) { $recommendation = 'REVISE' }
elseif ($deferCount -gt 0) { $recommendation = 'DEFER' }

$testPassedValue = 0
$testFailedValue = -1
$testTotalValue = 0
$candidateHeadValue = ''
$reportValidValue = $false
$executionStateValue = 'UNKNOWN'
$acceptedMilestoneValue = -1
if ($membersPresent) {
    $testPassedValue = [int](Get-ExactProperty $summary 'passed' 0)
    $testFailedValue = [int](Get-ExactProperty $summary 'failed' -1)
    $testTotalValue = [int](Get-ExactProperty $summary 'total' 0)
    $candidateHeadValue = [string](Get-ExactProperty $summary 'candidateHeadSha' '')
    $reportValidValue = [bool](Get-ExactProperty $campaignReport 'valid' $false)
    $executionStateValue = [string](Get-ExactProperty $campaignReport 'executionState' 'UNKNOWN')
    $acceptedMilestoneValue = @((Get-ExactProperty (Get-ExactProperty $campaignReport 'plan') 'acceptedMilestones' @())).Count
}
$review = [pscustomobject][ordered]@{
    schemaVersion='sharnou.dga-0-2r-review/1'
    reviewerImplementation=[pscustomobject][ordered]@{
        id='DGA-0.2R-DETERMINISTIC-AUDITOR'
        version='1.0.0'
        implementation='Separate deterministic PowerShell implementation. No DGA-0.2 source functions are reused.'
        sourceSha256=$reviewerSha
        gitBlobSha1=$reviewerBlob
        runtime=$PSVersionTable.PSVersion.ToString()
        mode='READ_ONLY_NO_CANDIDATE_CODE_EXECUTION'
    }
    target=[pscustomobject][ordered]@{
        repository=[string](Get-ExactProperty $manifest 'repository')
        pullRequest=[int](Get-ExactProperty $manifest 'pullRequest')
        headSha=$actualHead
        baseSha=$baseSha
        mergeBaseSha=$mergeBase
        changedFiles=$actualPaths
        sourceBlobResults=@($blobResults.ToArray())
    }
    windowsEvidence=[pscustomobject][ordered]@{
        workflowRunId=[long](Get-ExactProperty $manifest 'workflowRunId')
        artifactId=[long](Get-ExactProperty $manifest 'artifactId')
        artifactSha256=$zipSha
        digestMatches=$zipMatches
        members=@($memberHashes.ToArray())
        testPassed=$testPassedValue
        testFailed=$testFailedValue
        testTotal=$testTotalValue
        candidateHeadSha=$candidateHeadValue
        reportValid=$reportValidValue
        executionState=$executionStateValue
        acceptedMilestoneCount=$acceptedMilestoneValue
        apiMetadataConsistent=$apiValid
        independentlyDownloadedByReviewer=$true
    }
    independentChecks=[pscustomobject][ordered]@{
        strictJsonCorpus=$corpus
        parsedCandidateFiles=@($astResults.ToArray())
        campaignNodeCount=$nodes.Count
        dgaNodeCount=$dgaCount
        adapterCounts=$adapterCounts
        topologicalOrder=@($sorted.ToArray())
        gfxManifestGitBlobSha1=$manifestBlob
        gfxSchemaGitBlobSha1=$schemaBlob
    }
    claims=@($script:Claims.ToArray())
    findings=@($script:Findings.ToArray())
    technicalRecommendation=$recommendation
    ownerDisposition='PENDING_NOT_INFERRED'
    executionAuthorization='DISABLED'
    limitations=@(
        'Candidate PowerShell source was inspected as AST data and was never imported or executed.',
        'The isolated reviewer workflow fetched the exact Actions run and artifact through read-only GitHub API access and rehashed the downloaded ZIP bytes.',
        'Official JSON Schema 2020-12 meta-schema execution remains NOT RUN.',
        'Live graphics source retrieval remains NOT RUN.',
        'No owner acceptance or GitHub approval or merge or release or process execution authorization is produced.'
    )
}
$reportPath = [System.IO.Path]::GetFullPath($env:DGA02R_REPORT_PATH)
$reportDirectory = [System.IO.Path]::GetDirectoryName($reportPath)
if (-not (Test-Path -LiteralPath $reportDirectory -PathType Container)) { [void][System.IO.Directory]::CreateDirectory($reportDirectory) }
$reportJson = ConvertTo-Json -InputObject $review -Depth 100 -Compress
$reportBytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($reportJson + [string][char]10)
[System.IO.File]::WriteAllBytes($reportPath,$reportBytes)
$reportSha = Get-Sha256 $reportBytes
[System.IO.File]::WriteAllText($reportPath + '.sha256',$reportSha + '  ' + [System.IO.Path]::GetFileName($reportPath) + [string][char]10,(New-Object System.Text.UTF8Encoding($false)))
Write-Host "DGA-0.2R recommendation: $recommendation"
Write-Host "DGA-0.2R blockers $blockerCount. REVISE claims $reviseCount. DEFER claims $deferCount."
Write-Host "DGA-0.2R report SHA-256: $reportSha"
if ($recommendation -eq 'REVISE') { exit 2 }
exit 0
 $errors }
    return [pscustomobject]@{ valid=($errors.Count -eq 0); errors=@($errors.ToArray()) }
}
function Test-RSchemaSemanticCorpus {
    $cases = New-Object System.Collections.ArrayList
    $add = {
        param($Name,$InstanceJson,$SchemaJson,$Expected)
        [void]$cases.Add([pscustomobject]@{
            name=$Name; instance=$InstanceJson; schema=$SchemaJson; expected=[bool]$Expected
        })
    }
    & $add 'ref local pass' '3' '{"$defs":{"positive":{"type":"integer","minimum":1}},"$ref":"#/$defs/positive"}' $true
    & $add 'ref local fail' '0' '{"$defs":{"positive":{"type":"integer","minimum":1}},"$ref":"#/$defs/positive"}' $false
    & $add 'ref unresolved fail-closed' '3' '{"$ref":"#/$defs/missing"}' $false
    & $add 'unsupported keyword fail-closed' '{"a":1}' '{"type":"object","unevaluatedProperties":false}' $false
    & $add 'integer type pass' '2' '{"type":"integer"}' $true
    & $add 'integer type mismatch' '"2"' '{"type":"integer"}' $false
    & $add 'number accepts integer' '2' '{"type":"number"}' $true
    & $add 'const exact pass' '"red"' '{"const":"red"}' $true
    & $add 'const mismatch' '"blue"' '{"const":"red"}' $false
    & $add 'enum membership' '"b"' '{"enum":["a","b"]}' $true
    & $add 'enum rejection' '"c"' '{"enum":["a","b"]}' $false
    & $add 'required property pass' '{"id":"x"}' '{"type":"object","required":["id"]}' $true
    & $add 'required property missing' '{"name":"x"}' '{"type":"object","required":["id"]}' $false
    & $add 'additional properties false pass' '{"id":"x"}' '{"type":"object","properties":{"id":{"type":"string"}},"additionalProperties":false}' $true
    & $add 'additional properties false reject' '{"id":"x","extra":1}' '{"type":"object","properties":{"id":{"type":"string"}},"additionalProperties":false}' $false
    & $add 'additional properties schema pass' '{"extra":3}' '{"type":"object","additionalProperties":{"type":"integer"}}' $true
    & $add 'additional properties schema reject' '{"extra":"3"}' '{"type":"object","additionalProperties":{"type":"integer"}}' $false
    & $add 'allOf pass' '5' '{"allOf":[{"type":"integer"},{"minimum":1},{"maximum":8}]}' $true
    & $add 'allOf reject' '9' '{"allOf":[{"type":"integer"},{"minimum":1},{"maximum":8}]}' $false
    & $add 'if then branch pass' '{"kind":"A","value":3}' '{"if":{"properties":{"kind":{"const":"A"}}},"then":{"required":["value"]}}' $true
    & $add 'if then branch reject' '{"kind":"A"}' '{"if":{"properties":{"kind":{"const":"A"}}},"then":{"required":["value"]}}' $false
    & $add 'if nonmatching branch' '{"kind":"B"}' '{"if":{"properties":{"kind":{"const":"A"}}},"then":{"required":["value"]}}' $true
    & $add 'string bounds pass' '"abc"' '{"type":"string","minLength":2,"maxLength":4}' $true
    & $add 'string minimum reject' '"a"' '{"type":"string","minLength":2}' $false
    & $add 'string pattern pass' '"AB12"' '{"type":"string","pattern":"^[A-Z]{2}[0-9]{2}$"}' $true
    & $add 'string pattern reject' '"ab12"' '{"type":"string","pattern":"^[A-Z]{2}[0-9]{2}$"}' $false
    & $add 'date format pass' '"2026-12-12"' '{"type":"string","format":"date"}' $true
    & $add 'date format reject' '"2026-02-30"' '{"type":"string","format":"date"}' $false
    & $add 'absolute URI pass' '"https://sharnou.dev/"' '{"type":"string","format":"uri"}' $true
    & $add 'relative URI reject' '"/local/path"' '{"type":"string","format":"uri"}' $false
    & $add 'unknown format fail-closed' '"x"' '{"type":"string","format":"email"}' $false
    & $add 'number minimum pass' '2' '{"type":"number","minimum":1,"maximum":3}' $true
    & $add 'number maximum reject' '4' '{"type":"number","maximum":3}' $false
    & $add 'array bounds pass' '[1,2]' '{"type":"array","minItems":1,"maxItems":2}' $true
    & $add 'array minimum reject' '[]' '{"type":"array","minItems":1}' $false
    & $add 'array unique pass' '[1,2]' '{"type":"array","uniqueItems":true}' $true
    & $add 'array unique reject' '[1,1]' '{"type":"array","uniqueItems":true}' $false
    & $add 'array items pass' '[1,2]' '{"type":"array","items":{"type":"integer"}}' $true
    & $add 'array items reject' '[1,"2"]' '{"type":"array","items":{"type":"integer"}}' $false
    & $add 'case sensitive schema keyword reject' '"x"' '{"TYPE":"string"}' $false

    $passed = 0
    $failed = New-Object System.Collections.ArrayList
    foreach ($case in $cases) {
        try {
            $instance = Read-StrictJsonBytes -Bytes ([System.Text.Encoding]::UTF8.GetBytes([string]$case.instance))
            $schema = Read-StrictJsonBytes -Bytes ([System.Text.Encoding]::UTF8.GetBytes([string]$case.schema))
            $result = Test-RIndependentSchema -Instance $instance -Schema $schema
            if ([bool]$result.valid -eq [bool]$case.expected) {
                $passed++
            } else {
                [void]$failed.Add([string]$case.name)
            }
        } catch {
            [void]$failed.Add([string]$case.name)
        }
    }
    return [pscustomobject]@{ passed=$passed; failed=@($failed.ToArray()); total=$cases.Count }
}
function Test-StrictReaderCorpus {
    $tests = New-Object System.Collections.ArrayList
    $jsonDuplicateExact = [string]::new([char[]](123,34,107,34,58,49,44,34,107,34,58,50,125))
    $jsonDuplicateEscaped = [string]::new([char[]](123,34,107,101,121,34,58,49,44,34,92,117,48,48,54,98,101,121,34,58,50,125))
    $jsonComment = [string]::new([char[]](123,34,118,34,58,49,47,42,120,42,47,125))
    $jsonTrailingComma = [string]::new([char[]](123,34,118,34,58,49,44,125))
    $jsonCaseDistinct = [string]::new([char[]](123,34,65,34,58,49,44,34,97,34,58,50,125))
    [void]$tests.Add([pscustomobject]@{ json=$jsonDuplicateExact; reject=$true })
    [void]$tests.Add([pscustomobject]@{ json=$jsonDuplicateEscaped; reject=$true })
    [void]$tests.Add([pscustomobject]@{ json=$jsonComment; reject=$true })
    [void]$tests.Add([pscustomobject]@{ json=$jsonTrailingComma; reject=$true })
    [void]$tests.Add([pscustomobject]@{ json=$jsonCaseDistinct; reject=$false })
    [void]$tests.Add([pscustomobject]@{ json='[]'; reject=$false })
    [void]$tests.Add([pscustomobject]@{ json='[1]'; reject=$false })
    [void]$tests.Add([pscustomobject]@{ json='[1,2,3]'; reject=$false })
    $passed = 0
    $failures = New-Object System.Collections.ArrayList
    foreach ($test in $tests) {
        $rejected = $false
        $value = $null
        try { $value = Read-StrictJsonBytes -Bytes ([System.Text.Encoding]::UTF8.GetBytes($test.json)) }
        catch { $rejected = $true }
        if ($rejected -eq $test.reject) {
            $passed++
        } else {
            [void]$failures.Add('Unexpected strict parser decision.')
        }
        if (-not $rejected -and $test.json -eq '{"A":1,"a":2}') {
            if ($value.Count -ne 2 -or $value['A'] -ne 1 -or $value['a'] -ne 2) {
                [void]$failures.Add('Case-distinct keys were not preserved.')
            }
        }
    }
    foreach ($bytes in @([byte[]](195,40),[byte[]](239,187,191,123,125))) {
        $rejected = $false
        try { $null = Read-StrictJsonBytes -Bytes $bytes } catch { $rejected = $true }
        if ($rejected) { $passed++ } else { [void]$failures.Add('Invalid UTF-8 or BOM was not rejected.') }
    }
    return [pscustomobject]@{ passed=$passed; failed=@($failures.ToArray()); total=$tests.Count + 2 }
}

$inputRoot = [System.IO.Path]::GetFullPath($env:DGA02R_INPUT_ROOT)
$candidateRoot = [System.IO.Path]::GetFullPath($env:DGA02R_CANDIDATE_ROOT)
$gfxRoot = [System.IO.Path]::GetFullPath($env:DGA02R_GFX_ROOT)
$manifestPath = Join-Path $inputRoot 'review-inputs.json'
$manifest = Read-StrictJsonFile -Path $manifestPath -MaximumBytes 1048576
$reviewerPath = $MyInvocation.MyCommand.Path
$reviewerBytes = [System.IO.File]::ReadAllBytes($reviewerPath)
$reviewerSha = Get-Sha256 $reviewerBytes
$reviewerBlob = Get-GitBlobSha1 $reviewerBytes

$targetSha = [string](Get-ExactProperty $manifest 'targetHeadSha' '')
$baseSha = [string](Get-ExactProperty $manifest 'baseSha' '')
$actualHead = Invoke-GitReadOnly -Root $candidateRoot -Arguments @('rev-parse','HEAD')
$mergeBase = Invoke-GitReadOnly -Root $candidateRoot -Arguments @('merge-base',$baseSha,$targetSha)
$changedText = Invoke-GitReadOnly -Root $candidateRoot -Arguments @('diff','--name-only',($baseSha + '...' + $targetSha))
$actualPaths = @($changedText -split [string][char]10 | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
$expectedPaths = @((Get-ExactProperty $manifest 'expectedChangedFiles' @()))
[Array]::Sort($actualPaths,[System.StringComparer]::Ordinal)
[Array]::Sort($expectedPaths,[System.StringComparer]::Ordinal)
$actualPathKey = [string]::Join([string][char]10,[string[]]$actualPaths)
$expectedPathKey = [string]::Join([string][char]10,[string[]]$expectedPaths)
$sourceValid = ($actualHead -ceq $targetSha) -and ($mergeBase -ceq $baseSha) -and
    ($actualPathKey -ceq $expectedPathKey)
$blobResults = New-Object System.Collections.ArrayList
foreach ($record in (Get-ExactProperty $manifest 'sourceBlobs' @())) {
    $path = [string](Get-ExactProperty $record 'path' '')
    $expectedBlob = [string](Get-ExactProperty $record 'gitBlobSha1' '')
    $file = Join-Path $candidateRoot ($path.Replace('/',[System.IO.Path]::DirectorySeparatorChar))
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
        $sourceValid = $false
        Add-Finding 'SRC-MISSING' 'BLOCKER' 'A pinned candidate source file was not found.'
        continue
    }
    $bytes = [System.IO.File]::ReadAllBytes($file)
    $blob = Get-GitBlobSha1 $bytes
    $sha256 = Get-Sha256 $bytes
    $matches = ($blob -ceq $expectedBlob)
    if (-not $matches) { $sourceValid = $false; Add-Finding 'SRC-BLOB' 'BLOCKER' 'A candidate Git blob identity did not match its pinned value.' }
    [void]$blobResults.Add([pscustomobject]@{ path=$path; gitBlobSha1=$blob; sha256=$sha256; byteLength=$bytes.Length; matches=$matches })
}
$sourceDisposition = 'REVISE'
if ($sourceValid -and $blobResults.Count -eq @((Get-ExactProperty $manifest 'sourceBlobs' @())).Count) { $sourceDisposition = 'ACCEPT' }
Add-Claim 'SRC-IDENTITY' $sourceDisposition 'The reviewer reconstructed the target head and source blob identities from raw bytes.' 'The target is fixed to the candidate head in the input manifest.'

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
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($fullPath,[ref]$tokens,[ref]$parseErrors)
    if (@($parseErrors).Count -gt 0) { $syntaxValid = $false; Add-Finding 'PS-SYNTAX' 'BLOCKER' 'A candidate PowerShell file contains syntax errors.' }
    $commands = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] },$true)
    foreach ($command in $commands) {
        $name = $command.GetCommandName()
        if ($null -ne $name -and $forbidden.Contains($name)) { $boundaryValid = $false; Add-Finding 'SEC-CMD' 'BLOCKER' 'A process, network or dynamic execution command was found.' }
    }
    $types = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.TypeExpressionAst] },$true)
    foreach ($type in $types) {
        if ([string]$type.TypeName.FullName -match '(System\.Diagnostics\.Process|System\.Net\.|System\.Runtime\.InteropServices\.Marshal)') {
            $boundaryValid = $false
            Add-Finding 'SEC-TYPE' 'BLOCKER' 'A restricted process or network type reference was found.'
        }
    }
    [void]$astResults.Add([pscustomobject]@{ path=$relative; parseErrorCount=@($parseErrors).Count; commandCount=$commands.Count })
}
$syntaxDisposition = 'REVISE'
if ($syntaxValid) { $syntaxDisposition = 'ACCEPT' }
Add-Claim 'PS-SYNTAX' $syntaxDisposition 'Candidate source was inspected as AST data. It was not imported or executed.' ''
$boundaryDisposition = 'REVISE'
if ($boundaryValid) { $boundaryDisposition = 'ACCEPT' }
Add-Claim 'EXECUTION-BOUNDARY' $boundaryDisposition 'PowerShell command and type ASTs were checked for dangerous process and network entry points.' 'Static analysis does not prove absence of all obfuscated behavior.'

$strictSource = $moduleText.Contains('System.Text.Json.JsonDocument') -and
    $moduleText.Contains('JsonCommentHandling]::Disallow') -and
    $moduleText.Contains('AllowTrailingCommas = $false')
$strictTests = $testText.Contains('reject exact duplicate JSON property names') -and
    $testText.Contains('Unicode escape') -and
    $testText.Contains('case-distinct JSON member names') -and
    $testText.Contains('reject non-standard JSON comments') -and
    $testText.Contains('reject non-standard JSON trailing commas')
$corpus = Test-StrictReaderCorpus
$corpusValid = (@($corpus.failed).Count -eq 0 -and $corpus.passed -eq $corpus.total)
$strictDisposition = 'REVISE'
if ($strictSource -and $strictTests -and $corpusValid) { $strictDisposition = 'ACCEPT' }
Add-Claim 'STRICT-JSON' $strictDisposition ('Independent strict-reader tests passed ' + $corpus.passed + ' of ' + $corpus.total + '.') 'The reviewer parser is separately implemented and does not invoke the candidate parser.'

$campaign = Read-StrictJsonFile -Path (Join-Path $candidateRoot 'Projects/DevAgent/EcosystemCampaign.v1.json')
$nodes = New-Object System.Collections.ArrayList
foreach ($item in (Get-ExactProperty $campaign 'milestones' @())) {
    [void]$nodes.Add([pscustomobject]@{ id=[string](Get-ExactProperty $item 'id'); dependencies=@(Get-ExactProperty $item 'dependsOn' @()); scope='DGA' })
}
$adapterCounts = [System.Collections.Generic.Dictionary[string,int]]::new([System.StringComparer]::Ordinal)
foreach ($adapter in (Get-ExactProperty $campaign 'workloadAdapters' @())) {
    $adapterId = [string](Get-ExactProperty $adapter 'adapterId')
    $sourceSnapshot = Get-ExactProperty $adapter 'sourceManifestSnapshot'
    if ($adapterId -ceq 'gfx-campaign-v1' -and $null -ne $sourceSnapshot) {
        $adapterMilestones = @(Get-ExactProperty $sourceSnapshot 'milestones' @())
    } else {
        $adapterMilestones = @(Get-ExactProperty $adapter 'milestones' @())
    }
    $adapterCounts[$adapterId] = $adapterMilestones.Count
    foreach ($item in $adapterMilestones) {
        [void]$nodes.Add([pscustomobject]@{ id=[string](Get-ExactProperty $item 'id'); dependencies=@(Get-ExactProperty $item 'dependsOn' @()); scope=$adapterId })
    }
}
$nodeMap = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
$indegree = [System.Collections.Generic.Dictionary[string,int]]::new([System.StringComparer]::Ordinal)
$outgoing = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
$dagValid = $true
foreach ($node in $nodes) {
    if ([string]::IsNullOrWhiteSpace($node.id) -or $nodeMap.ContainsKey($node.id)) {
        $dagValid = $false
        Add-Finding 'DAG-ID' 'BLOCKER' 'An empty or duplicate global milestone ID was found.'
        continue
    }
    $nodeMap.Add($node.id,$node)
    $indegree.Add($node.id,0)
    $outgoing.Add($node.id,(New-Object System.Collections.ArrayList))
}
foreach ($node in $nodes) {
    if (-not $nodeMap.ContainsKey($node.id)) { continue }
    $seenDependencies = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($dependency in $node.dependencies) {
        if (-not $seenDependencies.Add([string]$dependency) -or [string]$dependency -ceq $node.id -or -not $nodeMap.ContainsKey([string]$dependency)) {
            $dagValid = $false
            Add-Finding 'DAG-EDGE' 'BLOCKER' 'A duplicate, self-referential or dangling dependency was found.'
            continue
        }
        $indegree[$node.id] = $indegree[$node.id] + 1
        [void]$outgoing[[string]$dependency].Add($node.id)
    }
}
$ready = New-Object System.Collections.ArrayList
foreach ($id in $indegree.Keys) { if ($indegree[$id] -eq 0) { [void]$ready.Add($id) } }
$sorted = New-Object System.Collections.ArrayList
while ($ready.Count -gt 0) {
    $values = [string[]]@($ready.ToArray())
    [Array]::Sort($values,[System.StringComparer]::Ordinal)
    $id = $values[0]
    [void]$ready.Remove($id)
    [void]$sorted.Add($id)
    foreach ($child in $outgoing[$id]) {
        $indegree[$child] = $indegree[$child] - 1
        if ($indegree[$child] -eq 0) { [void]$ready.Add($child) }
    }
}
if ($sorted.Count -ne $nodes.Count) { $dagValid = $false; Add-Finding 'DAG-CYCLE' 'BLOCKER' 'The dependency graph contains a cycle.' }
$dgaCount = @($nodes | Where-Object { $_.scope -ceq 'DGA' }).Count
$countsValid = ($nodes.Count -eq 34 -and $dgaCount -eq 11 -and
    $adapterCounts['gfx-campaign-v1'] -eq 11 -and
    $adapterCounts['pixel-art-engine-v1'] -eq 6 -and
    $adapterCounts['hybrid-25d-engine-v1'] -eq 6)
if (-not $countsValid) { $dagValid = $false; Add-Finding 'DAG-COUNTS' 'BLOCKER' 'The retained campaign graph or adapter counts do not match expected values.' }
$dagDisposition = 'REVISE'
if ($dagValid) { $dagDisposition = 'ACCEPT' }
Add-Claim 'DAG-PLAN' $dagDisposition 'The reviewer rebuilt the 34-node multi-workload DAG and sorted it independently.' ''

$gfxAdapter = @((Get-ExactProperty $campaign 'workloadAdapters' @()) | Where-Object { (Get-ExactProperty $_ 'adapterId') -ceq 'gfx-campaign-v1' }) | Select-Object -First 1
$gfxManifestBytes = [System.IO.File]::ReadAllBytes((Join-Path $gfxRoot 'Projects/DevAgent/GfxCampaign.v1.json'))
$gfxSchemaBytes = [System.IO.File]::ReadAllBytes((Join-Path $gfxRoot 'Schemas/DevAgent/GfxCampaign.v1.schema.json'))
$gfxManifest = Read-StrictJsonBytes -Bytes $gfxManifestBytes
$gfxSchema = Read-StrictJsonBytes -Bytes $gfxSchemaBytes
$manifestBlob = Get-GitBlobSha1 $gfxManifestBytes
$schemaBlob = Get-GitBlobSha1 $gfxSchemaBytes
$gfxValid = ((Convert-CanonicalJson $gfxManifest) -ceq (Convert-CanonicalJson (Get-ExactProperty $gfxAdapter 'sourceManifestSnapshot'))) -and
    ((Convert-CanonicalJson $gfxSchema) -ceq (Convert-CanonicalJson (Get-ExactProperty $gfxAdapter 'sourceSchemaSnapshot'))) -and
    ($manifestBlob -ceq [string](Get-ExactProperty $gfxAdapter 'sourceGitBlobSha')) -and
    ($schemaBlob -ceq [string](Get-ExactProperty $gfxAdapter 'sourceSchemaGitBlobSha'))
$gfxDisposition = 'REVISE'
if ($gfxValid) { $gfxDisposition = 'ACCEPT' }
Add-Claim 'GFX-ADAPTER' $gfxDisposition 'Pinned graphics source files were rehashed and compared with embedded adapter snapshots.' 'Live GFX source retrieval was not run.'

$zipName = [string](Get-ExactProperty $manifest 'artifactZipName')
$zipPath = Join-Path $inputRoot $zipName
$zipBytes = [System.IO.File]::ReadAllBytes($zipPath)
$zipSha = Get-Sha256 $zipBytes
$expectedZipSha = [string](Get-ExactProperty $manifest 'artifactSha256')
$zipMatches = ($zipSha -ceq $expectedZipSha)
if (-not $zipMatches) { Add-Finding 'ARTIFACT-HASH' 'BLOCKER' 'The staged artifact ZIP digest differs from its pinned digest.' }
$memory = [System.IO.MemoryStream]::new($zipBytes)
$archive = [System.IO.Compression.ZipArchive]::new($memory,[System.IO.Compression.ZipArchiveMode]::Read,$false)
$memberHashes = New-Object System.Collections.ArrayList
$documents = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
try {
    foreach ($entry in $archive.Entries) {
        $memberMemory = New-Object System.IO.MemoryStream
        $entryStream = $entry.Open()
        try { $entryStream.CopyTo($memberMemory) } finally { $entryStream.Dispose() }
        $memberBytes = $memberMemory.ToArray()
        $memberMemory.Dispose()
        [void]$memberHashes.Add([pscustomobject]@{ name=$entry.FullName; byteLength=$memberBytes.Length; sha256=(Get-Sha256 $memberBytes) })
        if ($entry.FullName.EndsWith('.json',[System.StringComparison]::OrdinalIgnoreCase)) {
            $documents.Add($entry.FullName,(Read-StrictJsonBytes -Bytes $memberBytes))
        }
    }
} finally {
    $archive.Dispose()
    $memory.Dispose()
}
$summaryName = 'DGA-0.2-TestSummary.json'
$evidenceName = 'DGA-0.2-TestEvidenceBundle.json'
$reportName = 'DGA-0.2-CampaignReport.json'
$membersPresent = $documents.ContainsKey($summaryName) -and $documents.ContainsKey($evidenceName) -and $documents.ContainsKey($reportName)
$artifactValid = $false
$summary = $null
$campaignReport = $null
$acceptedCount = -1
if ($membersPresent) {
    $summary = $documents[$summaryName]
    $campaignReport = $documents[$reportName]
    $plan = Get-ExactProperty $campaignReport 'plan'
    $acceptedCount = @(Get-ExactProperty $plan 'acceptedMilestones' @()).Count
    $passed = [int](Get-ExactProperty $summary 'passed' -1)
    $failed = [int](Get-ExactProperty $summary 'failed' -1)
    $total = [int](Get-ExactProperty $summary 'total' -1)
    $artifactValid = $zipMatches -and $passed -gt 0 -and $failed -eq 0 -and $total -eq $passed -and
        ((Get-ExactProperty $summary 'result') -ceq 'PASS') -and
        ((Get-ExactProperty $summary 'candidateHeadSha') -ceq $targetSha) -and
        ((Get-ExactProperty $campaignReport 'valid') -eq $true) -and
        ((Get-ExactProperty $campaignReport 'executionState') -ceq 'DISABLED') -and
        ($acceptedCount -eq 0)
}
if (-not $artifactValid) { Add-Finding 'ARTIFACT-REPORT' 'BLOCKER' 'The test summary or campaign report does not bind to the exact candidate head and disabled execution.' }

$runRecord = Read-StrictJsonFile -Path (Join-Path $inputRoot 'workflow-run.json') -MaximumBytes 1048576
$artifactResponse = Read-StrictJsonFile -Path (Join-Path $inputRoot 'workflow-artifact.json') -MaximumBytes 1048576
$artifactRows = @((Get-ExactProperty $artifactResponse 'artifacts' @()))
$pullRequests = @((Get-ExactProperty $runRecord 'pull_requests' @()))
$artifactRecord = if ($artifactRows.Count -eq 1) { $artifactRows[0] } else { $null }
$pullRequest = if ($pullRequests.Count -eq 1) { $pullRequests[0] } else { $null }
$workflowHead = [string](Get-ExactProperty $runRecord 'head_sha' '')
$prHead = [string](Get-ExactProperty (Get-ExactProperty $pullRequest 'head') 'sha' '')
$prBase = [string](Get-ExactProperty (Get-ExactProperty $pullRequest 'base') 'sha' '')
$artifactWorkflow = Get-ExactProperty $artifactRecord 'workflow_run'
$apiValid = ($workflowHead -ceq $targetSha) -and ($prHead -ceq $targetSha) -and ($prBase -ceq $baseSha) -and
    ((Get-ExactProperty $runRecord 'status') -ceq 'completed') -and
    ((Get-ExactProperty $runRecord 'conclusion') -ceq 'success') -and
    ([long](Get-ExactProperty $runRecord 'id' 0) -eq [long](Get-ExactProperty $manifest 'workflowRunId' 0)) -and
    ([long](Get-ExactProperty $artifactRecord 'id' 0) -eq [long](Get-ExactProperty $manifest 'artifactId' 0)) -and
    ((Get-ExactProperty $artifactRecord 'digest') -ceq ('sha256:' + $zipSha)) -and
    ([long](Get-ExactProperty $artifactWorkflow 'id' 0) -eq [long](Get-ExactProperty $manifest 'workflowRunId' 0)) -and
    ((Get-ExactProperty $artifactWorkflow 'head_sha') -ceq $targetSha)
if (-not $apiValid) { Add-Finding 'API-BINDING' 'BLOCKER' 'The workflow or artifact metadata is not bound to the pinned target.' }
$artifactDisposition = 'REVISE'
if ($artifactValid -and $apiValid) { $artifactDisposition = 'ACCEPT' }
Add-Claim 'WINDOWS-CI-ARTIFACT' $artifactDisposition 'The actual staged artifact ZIP bytes and raw API metadata were checked.' 'Read-only GitHub API snapshots and artifact ZIP bytes were fetched by the isolated reviewer workflow.'

Add-Claim 'JSON-SCHEMA-2020-12-META' 'DEFER' 'The declared JSON Schema subset was statically reviewed.' 'Official JSON Schema 2020-12 meta-schema execution was not run.'
Add-Claim 'LIVE-GFX-RETRIEVAL' 'DEFER' 'Pinned graphics source bytes were compared with embedded snapshots.' 'Live source retrieval was not run.'
Add-Claim 'PRODUCT-RUNTIME-GPU' 'EXCLUDE' 'Product executable and GPU runtime qualification are outside this milestone.' 'This review covers only the campaign validator.'
Add-Claim 'OWNER-DISPOSITION' 'DEFER' 'The reviewer does not create owner acceptance.' 'The baseline and campaign owner dispositions remain separate gates.'

$blockerCount = @($script:Findings | Where-Object { $_.severity -eq 'BLOCKER' }).Count
$reviseCount = @($script:Claims | Where-Object { $_.disposition -eq 'REVISE' }).Count
$deferCount = @($script:Claims | Where-Object { $_.disposition -eq 'DEFER' }).Count
$recommendation = 'ACCEPT'
if ($blockerCount -gt 0 -or $reviseCount -gt 0) { $recommendation = 'REVISE' }
elseif ($deferCount -gt 0) { $recommendation = 'DEFER' }

$testPassedValue = 0
$testFailedValue = -1
$testTotalValue = 0
$candidateHeadValue = ''
$reportValidValue = $false
$executionStateValue = 'UNKNOWN'
$acceptedMilestoneValue = -1
if ($membersPresent) {
    $testPassedValue = [int](Get-ExactProperty $summary 'passed' 0)
    $testFailedValue = [int](Get-ExactProperty $summary 'failed' -1)
    $testTotalValue = [int](Get-ExactProperty $summary 'total' 0)
    $candidateHeadValue = [string](Get-ExactProperty $summary 'candidateHeadSha' '')
    $reportValidValue = [bool](Get-ExactProperty $campaignReport 'valid' $false)
    $executionStateValue = [string](Get-ExactProperty $campaignReport 'executionState' 'UNKNOWN')
    $acceptedMilestoneValue = @((Get-ExactProperty (Get-ExactProperty $campaignReport 'plan') 'acceptedMilestones' @())).Count
}
$review = [pscustomobject][ordered]@{
    schemaVersion='sharnou.dga-0-2r-review/1'
    reviewerImplementation=[pscustomobject][ordered]@{
        id='DGA-0.2R-DETERMINISTIC-AUDITOR'
        version='1.0.0'
        implementation='Separate deterministic PowerShell implementation. No DGA-0.2 source functions are reused.'
        sourceSha256=$reviewerSha
        gitBlobSha1=$reviewerBlob
        runtime=$PSVersionTable.PSVersion.ToString()
        mode='READ_ONLY_NO_CANDIDATE_CODE_EXECUTION'
    }
    target=[pscustomobject][ordered]@{
        repository=[string](Get-ExactProperty $manifest 'repository')
        pullRequest=[int](Get-ExactProperty $manifest 'pullRequest')
        headSha=$actualHead
        baseSha=$baseSha
        mergeBaseSha=$mergeBase
        changedFiles=$actualPaths
        sourceBlobResults=@($blobResults.ToArray())
    }
    windowsEvidence=[pscustomobject][ordered]@{
        workflowRunId=[long](Get-ExactProperty $manifest 'workflowRunId')
        artifactId=[long](Get-ExactProperty $manifest 'artifactId')
        artifactSha256=$zipSha
        digestMatches=$zipMatches
        members=@($memberHashes.ToArray())
        testPassed=$testPassedValue
        testFailed=$testFailedValue
        testTotal=$testTotalValue
        candidateHeadSha=$candidateHeadValue
        reportValid=$reportValidValue
        executionState=$executionStateValue
        acceptedMilestoneCount=$acceptedMilestoneValue
        apiMetadataConsistent=$apiValid
        independentlyDownloadedByReviewer=$true
    }
    independentChecks=[pscustomobject][ordered]@{
        strictJsonCorpus=$corpus
        parsedCandidateFiles=@($astResults.ToArray())
        campaignNodeCount=$nodes.Count
        dgaNodeCount=$dgaCount
        adapterCounts=$adapterCounts
        topologicalOrder=@($sorted.ToArray())
        gfxManifestGitBlobSha1=$manifestBlob
        gfxSchemaGitBlobSha1=$schemaBlob
    }
    claims=@($script:Claims.ToArray())
    findings=@($script:Findings.ToArray())
    technicalRecommendation=$recommendation
    ownerDisposition='PENDING_NOT_INFERRED'
    executionAuthorization='DISABLED'
    limitations=@(
        'Candidate PowerShell source was inspected as AST data and was never imported or executed.',
        'The isolated reviewer workflow fetched the exact Actions run and artifact through read-only GitHub API access and rehashed the downloaded ZIP bytes.',
        'Official JSON Schema 2020-12 meta-schema execution remains NOT RUN.',
        'Live graphics source retrieval remains NOT RUN.',
        'No owner acceptance or GitHub approval or merge or release or process execution authorization is produced.'
    )
}
$reportPath = [System.IO.Path]::GetFullPath($env:DGA02R_REPORT_PATH)
$reportDirectory = [System.IO.Path]::GetDirectoryName($reportPath)
if (-not (Test-Path -LiteralPath $reportDirectory -PathType Container)) { [void][System.IO.Directory]::CreateDirectory($reportDirectory) }
$reportJson = ConvertTo-Json -InputObject $review -Depth 100 -Compress
$reportBytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($reportJson + [string][char]10)
[System.IO.File]::WriteAllBytes($reportPath,$reportBytes)
$reportSha = Get-Sha256 $reportBytes
[System.IO.File]::WriteAllText($reportPath + '.sha256',$reportSha + '  ' + [System.IO.Path]::GetFileName($reportPath) + [string][char]10,(New-Object System.Text.UTF8Encoding($false)))
Write-Host "DGA-0.2R recommendation: $recommendation"
Write-Host "DGA-0.2R blockers $blockerCount. REVISE claims $reviseCount. DEFER claims $deferCount."
Write-Host "DGA-0.2R report SHA-256: $reportSha"
if ($recommendation -eq 'REVISE') { exit 2 }
exit 0
