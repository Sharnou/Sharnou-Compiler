[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
trap {
    Write-Host ('DGA02R_EXCEPTION: ' + $_.Exception.ToString())
    Write-Host ('DGA02R_SCRIPTSTACK: ' + $_.ScriptStackTrace)
    throw
}

# Separate deterministic read-only auditor. This file never imports DGA-0.2.
$script:Findings = New-Object System.Collections.ArrayList
$script:Claims = New-Object System.Collections.ArrayList

function Add-RClaim {
    param([string]$Id,[string]$Disposition,[string]$Evidence,[string]$Limit = '')
    $null = $script:Claims.Add([pscustomobject][ordered]@{
        id=$Id; disposition=$Disposition; evidence=$Evidence; limitation=$Limit
    })
}
function Add-RFinding {
    param([string]$Id,[string]$Severity,[string]$Message)
    $null = $script:Findings.Add([pscustomobject][ordered]@{
        id=$Id; severity=$Severity; message=$Message
    })
}
function Get-RProperty {
    param([AllowNull()][object]$Object,[string]$Name,[object]$Default = $null)
    if ($null -eq $Object) { return $Default }
    if ($Object -is [System.Collections.IDictionary]) {
        foreach ($key in $Object.Keys) {
            if ([string]$key -ceq $Name) { return ,$Object[$key] }
        }
        return $Default
    }
    foreach ($property in $Object.PSObject.Properties) {
        if ([string]$property.Name -ceq $Name) { return ,$property.Value }
    }
    return $Default
}
function Get-RCount {
    param([AllowNull()][object]$Value)
    if ($null -eq $Value) { return 0 }
    if ($Value -is [string]) { return 1 }
    if ($Value -is [System.Collections.ICollection]) { return [int]$Value.Count }
    return 1
}
function ConvertFrom-RJsonElement {
    param([Parameter(Mandatory=$true)][System.Text.Json.JsonElement]$Element,[string]$Path = '$')
    switch ($Element.ValueKind.ToString()) {
        'Object' {
            $map = [System.Collections.Specialized.OrderedDictionary]::new([System.StringComparer]::Ordinal)
            $names = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
            foreach ($member in $Element.EnumerateObject()) {
                $name = [string]$member.Name
                if (-not $names.Add($name)) { throw "DGA-0.2R: duplicate decoded member '$name' at $Path." }
                $childPath = $Path + '/' + $name.Replace('~','~0').Replace('/','~1')
                $child = ConvertFrom-RJsonElement -Element $member.Value -Path $childPath
                $map.Add($name,$child)
            }
            return ,$map
        }
        'Array' {
            $items = New-Object System.Collections.ArrayList
            $i = 0
            foreach ($element in $Element.EnumerateArray()) {
                $child = ConvertFrom-RJsonElement -Element $element -Path ($Path + '[' + $i + ']')
                $null = $items.Add($child)
                $i++
            }
            return ,($items.ToArray())
        }
        'String' { return $Element.GetString() }
        'Number' {
            [long]$signed = 0
            if ($Element.TryGetInt64([ref]$signed)) { return $signed }
            [decimal]$decimal = 0
            if ($Element.TryGetDecimal([ref]$decimal)) { return $decimal }
            [double]$floating = 0
            if ($Element.TryGetDouble([ref]$floating) -and -not [double]::IsInfinity($floating) -and -not [double]::IsNaN($floating)) { return $floating }
            throw "DGA-0.2R: numeric value outside supported range at $Path."
        }
        'True' { return $true }
        'False' { return $false }
        'Null' { return $null }
        default { throw "DGA-0.2R: unsupported JSON token $($Element.ValueKind) at $Path." }
    }
}
function Read-RStrictJsonBytes {
    param([Parameter(Mandatory=$true)][byte[]]$Bytes,[int]$MaximumBytes = 4194304,[string]$Label = 'JSON input')
    if ($Bytes.Length -gt $MaximumBytes) { throw "$Label exceeds $MaximumBytes bytes." }
    if ($Bytes.Length -ge 3 -and $Bytes[0] -eq 0xEF -and $Bytes[1] -eq 0xBB -and $Bytes[2] -eq 0xBF) { throw "$Label contains a forbidden UTF-8 BOM." }
    $decoder = [System.Text.UTF8Encoding]::new($false,$true)
    $text = $decoder.GetString($Bytes)
    $options = [System.Text.Json.JsonDocumentOptions]::new()
    $options.AllowTrailingCommas = $false
    $options.CommentHandling = [System.Text.Json.JsonCommentHandling]::Disallow
    $options.MaxDepth = 256
    $document = $null
    try {
        $document = [System.Text.Json.JsonDocument]::Parse($text,$options)
        return ,(ConvertFrom-RJsonElement -Element $document.RootElement -Path '    } finally {
        if ($null -ne $document) { $document.Dispose() }
    }
}
function Read-RStrictJsonFile {
    param([Parameter(Mandatory=$true)][string]$Path,[int]$MaximumBytes = 4194304)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Required input missing: $Path" }
    $file = Get-Item -LiteralPath $Path
    if ($file.Length -gt $MaximumBytes) { throw "Input exceeds byte limit: $Path" }
    return ,(Read-RStrictJsonBytes -Bytes ([System.IO.File]::ReadAllBytes($file.FullName)) -MaximumBytes $MaximumBytes -Label $file.Name)
}
function ConvertTo-RCanonicalJson {
    param([AllowNull()][object]$Value)
    if ($null -eq $Value) { return 'null' }
    if ($Value -is [string]) { return [System.Text.Json.JsonSerializer]::Serialize([string]$Value) }
    if ($Value -is [bool]) { if ($Value) { return 'true' } else { return 'false' } }
    if ($Value -is [System.Collections.IDictionary]) {
        $keys = [string[]]@($Value.Keys | ForEach-Object { [string]$_ })
        [Array]::Sort($keys,[System.StringComparer]::Ordinal)
        $members = New-Object System.Collections.ArrayList
        foreach ($key in $keys) {
            $quoted = [System.Text.Json.JsonSerializer]::Serialize($key)
            $encoded = ConvertTo-RCanonicalJson -Value $Value[$key]
            $null = $members.Add($quoted + ':' + $encoded)
        }
        return '{' + [string]::Join(',', [string[]]@($members.ToArray())) + '}'
    }
    if (($Value -is [System.Array]) -or ($Value -is [System.Collections.IList])) {
        $items = New-Object System.Collections.ArrayList
        foreach ($item in $Value) { $null = $items.Add((ConvertTo-RCanonicalJson -Value $item)) }
        return '[' + [string]::Join(',', [string[]]@($items.ToArray())) + ']'
    }
    if (($Value -is [byte]) -or ($Value -is [int16]) -or ($Value -is [int32]) -or ($Value -is [int64]) -or
        ($Value -is [uint16]) -or ($Value -is [uint32]) -or ($Value -is [uint64])) {
        return [System.Convert]::ToString($Value,[Globalization.CultureInfo]::InvariantCulture)
    }
    if ($Value -is [decimal]) { return $Value.ToString('G29',[Globalization.CultureInfo]::InvariantCulture) }
    if (($Value -is [single]) -or ($Value -is [double])) {
        $number = [double]$Value
        if ([double]::IsNaN($number) -or [double]::IsInfinity($number)) { throw 'Non-finite number is not JSON.' }
        return $number.ToString('R',[Globalization.CultureInfo]::InvariantCulture)
    }
    throw "Unsupported canonical JSON value type: $($Value.GetType().FullName)"
}
function Get-RGitBlobSha1 {
    param([Parameter(Mandatory=$true)][byte[]]$Bytes)
    $header = [System.Text.Encoding]::ASCII.GetBytes('blob ' + $Bytes.Length + [char]0)
    $payload = New-Object byte[] ($header.Length + $Bytes.Length)
    [Buffer]::BlockCopy($header,0,$payload,0,$header.Length)
    [Buffer]::BlockCopy($Bytes,0,$payload,$header.Length,$Bytes.Length)
    $sha = [System.Security.Cryptography.SHA1]::Create()
    try { return ([Convert]::ToHexString($sha.ComputeHash($payload))).ToLowerInvariant() }
    finally { $sha.Dispose() }
}
function Get-RSha256 {
    param([Parameter(Mandatory=$true)][byte[]]$Bytes)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return ([Convert]::ToHexString($sha.ComputeHash($Bytes))).ToLowerInvariant() }
    finally { $sha.Dispose() }
}
function Invoke-RGitReadOnly {
    param([string]$RepositoryRoot,[string[]]$Arguments)
    $output = & git -C $RepositoryRoot @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) { $argumentText = [string]::Join(' ',[string[]]$Arguments); throw ("Read-only Git query failed: git " + $argumentText + ": " + $output) }
    return ([string]::Join([string][char]10,[string[]]@($output))).Trim()
}
function Assert-RCondition {
    param([bool]$Condition,[string]$FindingId,[string]$Message)
    if (-not $Condition) { Add-RFinding -Id $FindingId -Severity 'BLOCKER' -Message $Message }
}
function Test-RStrictParserAdversarialCorpus {
    # Build JSON fixtures from Unicode code points so PowerShell parser quoting
    # cannot reinterpret embedded JSON quotes or separators.
    $jsonDuplicateExact = -join ([char[]](123,34,107,34,58,49,44,34,107,34,58,50,125))
    $jsonDuplicateEscaped = -join ([char[]](123,34,107,101,121,34,58,49,44,34,92,117,48,48,54,98,101,121,34,58,50,125))
    $jsonNestedDuplicate = -join ([char[]](123,34,111,117,116,101,114,34,58,123,34,118,34,58,49,44,34,118,34,58,50,125,125))
    $jsonComment = -join ([char[]](123,34,118,34,58,49,47,42,120,42,47,125))
    $jsonTrailingComma = -join ([char[]](123,34,118,34,58,49,44,125))
    $jsonCaseDistinct = -join ([char[]](123,34,65,34,58,49,44,34,97,34,58,50,125))
    $jsonNestedArrays = -join ([char[]](123,34,120,34,58,91,91,93,44,91,49,93,93,125))
    $tests = @(
        [pscustomobject]@{ name='duplicate exact key'; json=$jsonDuplicateExact; reject=$true },
        [pscustomobject]@{ name='duplicate escaped key'; json=$jsonDuplicateEscaped; reject=$true },
        [pscustomobject]@{ name='nested duplicate'; json=$jsonNestedDuplicate; reject=$true },
        [pscustomobject]@{ name='comment'; json=$jsonComment; reject=$true },
        [pscustomobject]@{ name='trailing comma'; json=$jsonTrailingComma; reject=$true },
        [pscustomobject]@{ name='case-distinct properties'; json=$jsonCaseDistinct; reject=$false },
        [pscustomobject]@{ name='empty array'; json='[]'; reject=$false },
        [pscustomobject]@{ name='singleton array'; json='[1]'; reject=$false },
        [pscustomobject]@{ name='multi array'; json='[1,2,3]'; reject=$false },
        [pscustomobject]@{ name='nested arrays'; json=$jsonNestedArrays; reject=$false }
    )
    $passed = 0
    $failed = New-Object System.Collections.ArrayList
    foreach ($test in $tests) {
        $caught = $false
        $value = $null
        try { $value = Read-RStrictJsonBytes -Bytes ([System.Text.Encoding]::UTF8.GetBytes($test.json)) -Label $test.name }
        catch { $caught = $true }
        if ($test.reject -eq $caught) { $passed++ } else { $null = $failed.Add($test.name) }
        if ($test.name -eq 'case-distinct properties' -and -not $caught) {
            if ($value.Count -ne 2 -or $value['A'] -ne 1 -or $value['a'] -ne 2) { $null = $failed.Add('case-distinct key preservation') }
        }
        if ($test.name -eq 'empty array' -and -not $caught -and $value.Count -ne 0) { $null = $failed.Add('empty array preservation') }
        if ($test.name -eq 'singleton array' -and -not $caught -and $value.Count -ne 1) { $null = $failed.Add('singleton array preservation') }
    }
    foreach ($pair in @(
        [pscustomobject]@{ name='malformed UTF-8'; bytes=[byte[]](0xC3,0x28) },
        [pscustomobject]@{ name='UTF-8 BOM'; bytes=[byte[]](0xEF,0xBB,0xBF,0x7B,0x7D) }
    )) {
        $rejected = $false
        try { $null = Read-RStrictJsonBytes -Bytes $pair.bytes } catch { $rejected = $true }
        if ($rejected) { $passed++ } else { $null = $failed.Add($pair.name) }
    }
    return [pscustomobject][ordered]@{ passed=$passed; failed=@($failed.ToArray()); total=($passed + $failed.Count) }
}

$inputRoot = [System.IO.Path]::GetFullPath($env:DGA02R_INPUT_ROOT)
$candidateRoot = [System.IO.Path]::GetFullPath($env:DGA02R_CANDIDATE_ROOT)
$gfxRoot = [System.IO.Path]::GetFullPath($env:DGA02R_GFX_ROOT)
$manifest = Read-RStrictJsonFile -Path (Join-Path $inputRoot 'review-inputs.json') -MaximumBytes 1048576
$reviewerPath = $MyInvocation.MyCommand.Path
$reviewerBytes = [System.IO.File]::ReadAllBytes($reviewerPath)
$reviewerSha256 = Get-RSha256 -Bytes $reviewerBytes
$reviewerBlobSha1 = Get-RGitBlobSha1 -Bytes $reviewerBytes

# 1. Blind-first source identity and byte hashing.
$actualHead = Invoke-RGitReadOnly -RepositoryRoot $candidateRoot -Arguments @('rev-parse','HEAD')
$actualMergeBase = Invoke-RGitReadOnly -RepositoryRoot $candidateRoot -Arguments @('merge-base',[string]$manifest.baseSha,[string]$manifest.targetHeadSha)
$changedText = Invoke-RGitReadOnly -RepositoryRoot $candidateRoot -Arguments @('diff','--name-only',([string]$manifest.baseSha + '...' + [string]$manifest.targetHeadSha))
$actualChanged = @($changedText -split ([string][char]10) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
$expectedChanged = @($manifest.expectedChangedFiles)
[Array]::Sort($actualChanged,[System.StringComparer]::Ordinal)
[Array]::Sort($expectedChanged,[System.StringComparer]::Ordinal)
Assert-RCondition ($actualHead -ceq [string]$manifest.targetHeadSha) 'SRC-001' "Checked-out HEAD $actualHead differs from pinned target $($manifest.targetHeadSha)."
Assert-RCondition ($actualMergeBase -ceq [string]$manifest.baseSha) 'SRC-002' "Merge base $actualMergeBase differs from pinned base $($manifest.baseSha)."
Assert-RCondition (([string]::Join([string][char]10,[string[]]$actualChanged)) -ceq ([string]::Join([string][char]10,[string[]]$expectedChanged))) 'SRC-003' 'Changed-file inventory differs from expected immutable PR file inventory.'

$blobResults = New-Object System.Collections.ArrayList
foreach ($record in $manifest.sourceBlobs) {
    $relative = [string]$record.path
    $filePath = Join-Path $candidateRoot ($relative.Replace('/',[System.IO.Path]::DirectorySeparatorChar))
    if (-not (Test-Path -LiteralPath $filePath -PathType Leaf)) {
        Add-RFinding -Id 'SRC-004' -Severity 'BLOCKER' -Message "Expected changed file absent: $relative"
        continue
    }
    $bytes = [System.IO.File]::ReadAllBytes($filePath)
    $blobSha = Get-RGitBlobSha1 -Bytes $bytes
    $sha256 = Get-RSha256 -Bytes $bytes
    $matches = ($blobSha -ceq [string]$record.gitBlobSha1)
    if (-not $matches) { Add-RFinding -Id 'SRC-005' -Severity 'BLOCKER' -Message "Git blob mismatch for ${relative}: expected $($record.gitBlobSha1), got $blobSha." }
    $null = $blobResults.Add([pscustomobject][ordered]@{
        path=$relative; gitBlobSha1=$blobSha; expectedGitBlobSha1=[string]$record.gitBlobSha1
        sha256=$sha256; byteLength=$bytes.Length; matches=$matches
    })
}
$sourceIdentityValid = ($actualHead -ceq [string]$manifest.targetHeadSha) -and
    ($actualMergeBase -ceq [string]$manifest.baseSha) -and
    (([string]::Join([string][char]10,[string[]]$actualChanged)) -ceq ([string]::Join([string][char]10,[string[]]$expectedChanged))) -and
    ((Get-RCount ($blobResults | Where-Object { -not $_.matches })) -eq 0) -and
    ($blobResults.Count -eq (Get-RCount (Get-RProperty $manifest 'sourceBlobs' @())))
$sourceDisposition = 'REVISE'
if ($sourceIdentityValid) { $sourceDisposition = 'ACCEPT' }
Add-RClaim -Id 'SRC-IDENTITY' -Disposition $sourceDisposition -Evidence 'Pinned head base merge-base paths and raw source blob hashes were reconstructed from file bytes.'

# 2. AST-only parse. No candidate file is imported or invoked.
$scriptFiles = @('Tools/DevAgent/EcosystemCampaign.psm1','Tools/DevAgent/Invoke-EcosystemCampaign.ps1','Tests/Test-EcosystemCampaign.ps1')
$forbiddenCommands = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($name in @('Start-Process','Invoke-Expression','Invoke-WebRequest','Invoke-RestMethod','Start-Job','Start-ThreadJob','Start-BitsTransfer','Add-Type')) { $null = $forbiddenCommands.Add($name) }
$syntaxValid = $true
$executionBoundaryValid = $true
$moduleText = ''
$testText = ''
$astSummary = New-Object System.Collections.ArrayList
foreach ($relative in $scriptFiles) {
    $full = Join-Path $candidateRoot ($relative.Replace('/',[System.IO.Path]::DirectorySeparatorChar))
    $text = [System.IO.File]::ReadAllText($full,(New-Object System.Text.UTF8Encoding($false,$true)))
    if ($relative -eq 'Tools/DevAgent/EcosystemCampaign.psm1') { $moduleText = $text }
    if ($relative -eq 'Tests/Test-EcosystemCampaign.ps1') { $testText = $text }
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($full,[ref]$tokens,[ref]$parseErrors)
    $parseErrorCount = Get-RCount $parseErrors
    if ($parseErrorCount -gt 0) {
        $syntaxValid = $false
        $parseMessage = ''
        foreach ($parseError in $parseErrors) {
            $parseMessage += [string]$parseError.Message
            $parseMessage += [string][char]10
        }
        Add-RFinding -Id 'PS-001' -Severity 'BLOCKER' -Message ("PowerShell syntax errors in " + $relative + ": " + $parseMessage)
    }
    $commands = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] },$true)
    foreach ($command in $commands) {
        $commandName = $command.GetCommandName()
        if ($null -ne $commandName -and $forbiddenCommands.Contains($commandName)) {
            $executionBoundaryValid = $false
            Add-RFinding -Id 'SEC-001' -Severity 'BLOCKER' -Message "Forbidden command '$commandName' in $relative at line $($command.Extent.StartLineNumber)."
        }
        if ($null -eq $commandName) {
            $executionBoundaryValid = $false
            Add-RFinding -Id 'SEC-002' -Severity 'DEFER' -Message "Dynamic command expression in $relative at line $($command.Extent.StartLineNumber)."
        }
    }
    $typeNodes = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.TypeExpressionAst] },$true)
    foreach ($typeNode in $typeNodes) {
        $typeName = [string]$typeNode.TypeName.FullName
        if ($typeName -match '(?i)(System\.Diagnostics\.Process|System\.Net\.|System\.Net\.Sockets|System\.Runtime\.InteropServices\.Marshal|Microsoft\.Win32\.SafeHandles)') {
            $executionBoundaryValid = $false
            Add-RFinding -Id 'SEC-003' -Severity 'BLOCKER' -Message "Restricted process/network/native type '$typeName' in $relative."
        }
    }
    $dynamicCount = Get-RCount ($commands | Where-Object { $null -eq $_.GetCommandName() })
    $null = $astSummary.Add([pscustomobject]@{ path=$relative; parseErrorCount=$parseErrorCount; commandCount=$commands.Count; dynamicCommandCount=$dynamicCount })
}
$syntaxDisposition = 'REVISE'
if ($syntaxValid) { $syntaxDisposition = 'ACCEPT' }
Add-RClaim -Id 'PS-SYNTAX' -Disposition $syntaxDisposition -Evidence 'Candidate PowerShell sources were parsed as AST data. No candidate source was imported or executed.'
$executionDisposition = 'REVISE'
if ($executionBoundaryValid) { $executionDisposition = 'ACCEPT' }
Add-RClaim -Id 'EXECUTION-BOUNDARY' -Disposition $executionDisposition -Evidence 'Command and type AST nodes were checked for process network job and native interop entry points.' -Limit 'Static AST inspection is not a proof against arbitrary obfuscated behavior.'

$strictSource = ($moduleText -match 'System\.Text\.Json\.JsonDocument') -and
    ($moduleText -match 'JsonCommentHandling\]::Disallow') -and
    ($moduleText -match 'AllowTrailingCommas\s*=\s*\$false') -and
    ($moduleText.Contains('UTF8Encoding($false, $true)') -or $moduleText.Contains('UTF8Encoding($false,$true)'))
$strictTests = ($testText -match 'duplicate exact JSON property') -and
    ($testText -match 'Unicode escape') -and
    ($testText -match 'case-distinct JSON member names') -and
    ($testText -match 'reject non-standard JSON comments') -and
    ($testText -match 'reject non-standard JSON trailing commas')
Assert-RCondition ($strictSource -and $strictTests) 'JSON-001' 'Strict JSON reader or duplicate/comment/trailing-comma adversarial tests are missing.'
$ordinalVocabulary = ($moduleText -match 'HashSet\[string\].*StringComparer\]::Ordinal') -and
    ($moduleText -match 'EcoSupportedSchemaKeywordSet\.Contains\(\[string\]\$key\)')
$caseKeywordFixture = ($testText -match "TYPE='string'") -and ($testText -match 'reject case-mismatched schema keywords')
Assert-RCondition ($ordinalVocabulary -and $caseKeywordFixture) 'SCH-001' 'Ordinal, case-sensitive fail-closed schema keyword set or its negative regression is missing.'
$strictCorpus = Test-RStrictParserAdversarialCorpus
$parserCorpusValid = ((Get-RCount (Get-RProperty $strictCorpus 'failed' @())) -eq 0 -and $strictCorpus.passed -eq $strictCorpus.total)
$strictDisposition = 'REVISE'
if ($parserCorpusValid -and $strictSource -and $strictTests) { $strictDisposition = 'ACCEPT' }
Add-RClaim -Id 'STRICT-JSON' -Disposition $strictDisposition -Evidence ("Independent strict-reader corpus: " + $strictCorpus.passed + '/' + $strictCorpus.total + ' passed. Separate parser implementation and negative fixtures.') -Limit 'Independent parser corpus does not import or execute the candidate DGA-0.2 parser.'

# 3. Independently reconstruct global milestone identities and dependency DAG.
$campaign = Read-RStrictJsonFile -Path (Join-Path $candidateRoot 'Projects/DevAgent/EcosystemCampaign.v1.json') -MaximumBytes 4194304
$campaignSchema = Read-RStrictJsonFile -Path (Join-Path $candidateRoot 'Schemas/DevAgent/EcosystemCampaign.v1.schema.json') -MaximumBytes 4194304
$nodes = New-Object System.Collections.ArrayList
foreach ($milestone in (Get-RProperty $campaign 'milestones' @())) {
    $null = $nodes.Add([pscustomobject]@{ id=[string](Get-RProperty $milestone 'id'); dependsOn=@(Get-RProperty $milestone 'dependsOn' @()); scope='DGA' })
}
$adapterCounts = @{}
foreach ($adapter in (Get-RProperty $campaign 'workloadAdapters' @())) {
    $adapterId = [string](Get-RProperty $adapter 'adapterId')
    $snapshot = Get-RProperty $adapter 'sourceManifestSnapshot'
    $milestones = if ($adapterId -ceq 'gfx-campaign-v1' -and $null -ne $snapshot) { @(Get-RProperty $snapshot 'milestones' @()) } else { @(Get-RProperty $adapter 'milestones' @()) }
    $adapterCounts[$adapterId] = $milestones.Count
    foreach ($milestone in $milestones) {
        $null = $nodes.Add([pscustomobject]@{ id=[string](Get-RProperty $milestone 'id'); dependsOn=@(Get-RProperty $milestone 'dependsOn' @()); scope=$adapterId })
    }
}
$nodeIndex = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
$indegree = [System.Collections.Generic.Dictionary[string,int]]::new([System.StringComparer]::Ordinal)
$outgoing = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
$dagValid = $true
foreach ($node in $nodes) {
    $id = [string]$node.id
    if ([string]::IsNullOrWhiteSpace($id) -or $nodeIndex.ContainsKey($id)) {
        $dagValid = $false
        Add-RFinding -Id 'DAG-001' -Severity 'BLOCKER' -Message "Empty or duplicate ordinal milestone ID '$id'."
        continue
    }
    $nodeIndex.Add($id,$node)
    $indegree.Add($id,0)
    $outgoing.Add($id,(New-Object System.Collections.ArrayList))
}
foreach ($node in $nodes) {
    $id = [string]$node.id
    if (-not $nodeIndex.ContainsKey($id)) { continue }
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($dependencyValue in @($node.dependsOn)) {
        $dependency = [string]$dependencyValue
        if (-not $seen.Add($dependency) -or $dependency -ceq $id -or -not $nodeIndex.ContainsKey($dependency)) {
            $dagValid = $false
            Add-RFinding -Id 'DAG-002' -Severity 'BLOCKER' -Message "Duplicate, self or dangling dependency '$id' -> '$dependency'."
            continue
        }
        $indegree[$id] = $indegree[$id] + 1
        $null = $outgoing[$dependency].Add($id)
    }
}
$ready = New-Object System.Collections.ArrayList
foreach ($key in $indegree.Keys) { if ($indegree[$key] -eq 0) { $null = $ready.Add($key) } }
$order = New-Object System.Collections.ArrayList
while ($ready.Count -gt 0) {
    $readyArray = [string[]]@($ready.ToArray())
    [Array]::Sort($readyArray,[System.StringComparer]::Ordinal)
    $current = $readyArray[0]
    $null = $ready.Remove($current)
    $null = $order.Add($current)
    foreach ($next in $outgoing[$current]) {
        $indegree[$next] = $indegree[$next] - 1
        if ($indegree[$next] -eq 0) { $null = $ready.Add($next) }
    }
}
if ($order.Count -ne $nodes.Count) {
    $dagValid = $false
    Add-RFinding -Id 'DAG-003' -Severity 'BLOCKER' -Message 'Independent Kahn topological sort did not consume all campaign nodes.'
}
$dgaCount = Get-RCount ($nodes | Where-Object { $_.scope -ceq 'DGA' })
$countsValid = ($nodes.Count -eq 34 -and $dgaCount -eq 11 -and $adapterCounts['gfx-campaign-v1'] -eq 11 -and
    $adapterCounts['pixel-art-engine-v1'] -eq 6 -and $adapterCounts['hybrid-25d-engine-v1'] -eq 6)
Assert-RCondition $countsValid 'DAG-004' 'Combined campaign node or workload adapter counts differ from the retained 34-node graph.'
$dagValid = $dagValid -and $countsValid
$dagDisposition = 'REVISE'
if ($dagValid) { $dagDisposition = 'ACCEPT' }
Add-RClaim -Id 'DAG-PLAN' -Disposition $dagDisposition -Evidence 'Independent ordinal DAG reconstruction completed and all 34 campaign nodes were ordered.'

# 4. Compare embedded GFX snapshot against immutable PR #43 source files.
$gfxAdapter = @((Get-RProperty $campaign 'workloadAdapters' @()) | Where-Object { (Get-RProperty $_ 'adapterId') -ceq 'gfx-campaign-v1' }) | Select-Object -First 1
$gfxManifestBytes = [System.IO.File]::ReadAllBytes((Join-Path $gfxRoot 'Projects/DevAgent/GfxCampaign.v1.json'))
$gfxSchemaBytes = [System.IO.File]::ReadAllBytes((Join-Path $gfxRoot 'Schemas/DevAgent/GfxCampaign.v1.schema.json'))
$gfxManifest = Read-RStrictJsonBytes -Bytes $gfxManifestBytes -MaximumBytes 4194304 -Label 'pinned GFX manifest'
$gfxSchema = Read-RStrictJsonBytes -Bytes $gfxSchemaBytes -MaximumBytes 4194304 -Label 'pinned GFX schema'
$embeddedManifest = Get-RProperty $gfxAdapter 'sourceManifestSnapshot'
$embeddedSchema = Get-RProperty $gfxAdapter 'sourceSchemaSnapshot'
$manifestBlob = Get-RGitBlobSha1 -Bytes $gfxManifestBytes
$schemaBlob = Get-RGitBlobSha1 -Bytes $gfxSchemaBytes
$gfxParity = ((ConvertTo-RCanonicalJson $gfxManifest) -ceq (ConvertTo-RCanonicalJson $embeddedManifest)) -and
    ((ConvertTo-RCanonicalJson $gfxSchema) -ceq (ConvertTo-RCanonicalJson $embeddedSchema)) -and
    ($manifestBlob -ceq [string](Get-RProperty $gfxAdapter 'sourceGitBlobSha')) -and
    ($schemaBlob -ceq [string](Get-RProperty $gfxAdapter 'sourceSchemaGitBlobSha')) -and
    ([string](Get-RProperty $gfxAdapter 'sourceHeadSha') -ceq [string]$manifest.gfxSourceHeadSha)
Assert-RCondition $gfxParity 'GFX-001' 'Embedded GFX manifest and schema do not match the immutable pinned source blob identities and bytes.'
$gfxDisposition = 'REVISE'
if ($gfxParity) { $gfxDisposition = 'ACCEPT' }
Add-RClaim -Id 'GFX-ADAPTER' -Disposition $gfxDisposition -Evidence ("Pinned GFX manifest blob " + $manifestBlob + ' and schema blob ' + $schemaBlob + ' were independently rehashed and compared.') -Limit 'Live network re-fetch is not performed by the isolated reviewer.'

# 5. Rehash actual staged ZIP bytes and inspect raw members.
$zipPath = Join-Path $inputRoot ([string]$manifest.artifactZipName)
$zipBytes = [System.IO.File]::ReadAllBytes($zipPath)
$zipSha = Get-RSha256 -Bytes $zipBytes
$zipDigestMatches = ($zipSha -ceq [string]$manifest.artifactSha256)
Assert-RCondition $zipDigestMatches 'ART-001' 'Actual ZIP bytes do not match pinned GitHub Actions artifact digest.'
$memoryStream = New-Object System.IO.MemoryStream(,$zipBytes)
$zip = [System.IO.Compression.ZipArchive]::new($memoryStream,[System.IO.Compression.ZipArchiveMode]::Read,$false)
$memberHashes = New-Object System.Collections.ArrayList
$memberDocuments = @{}
try {
    foreach ($entry in $zip.Entries) {
        $buffer = New-Object System.IO.MemoryStream
        $stream = $entry.Open()
        try { $stream.CopyTo($buffer) } finally { $stream.Dispose() }
        $memberBytes = $buffer.ToArray()
        $buffer.Dispose()
        $null = $memberHashes.Add([pscustomobject]@{ name=$entry.FullName; byteLength=$memberBytes.Length; sha256=(Get-RSha256 -Bytes $memberBytes) })
        if ($entry.FullName -match '\.json$') {
            $memberDocuments[$entry.FullName] = Read-RStrictJsonBytes -Bytes $memberBytes -MaximumBytes 4194304 -Label $entry.FullName
        }
    }
} finally {
    $zip.Dispose()
    $memoryStream.Dispose()
}
$summaryName = 'DGA-0.2-TestSummary.json'
$bundleName = 'DGA-0.2-TestEvidenceBundle.json'
$reportName = 'DGA-0.2-CampaignReport.json'
$membersPresent = $memberDocuments.ContainsKey($summaryName) -and $memberDocuments.ContainsKey($bundleName) -and $memberDocuments.ContainsKey($reportName)
$artifactValid = $false
$summary = $null
$campaignReport = $null
if ($membersPresent) {
    $summary = $memberDocuments[$summaryName]
    $campaignReport = $memberDocuments[$reportName]
    $plan = Get-RProperty $campaignReport 'plan'
    $acceptedCount = Get-RCount (Get-RProperty $plan 'acceptedMilestones' @())
    $artifactValid = $zipDigestMatches -and
        ([int](Get-RProperty $summary 'passed' -1) -gt 0) -and
        ([int](Get-RProperty $summary 'failed' -1) -eq 0) -and
        ([int](Get-RProperty $summary 'total' -1) -eq [int](Get-RProperty $summary 'passed' 0)) -and
        ((Get-RProperty $summary 'result') -ceq 'PASS') -and
        ((Get-RProperty $summary 'candidateHeadSha') -ceq [string]$manifest.targetHeadSha) -and
        ((Get-RProperty $campaignReport 'valid') -eq $true) -and
        ((Get-RProperty $campaignReport 'executionState') -ceq 'DISABLED') -and
        ($acceptedCount -eq 0)
}
Assert-RCondition $artifactValid 'ART-002' 'Artifact members or test/report fields do not bind to the exact candidate head and disabled execution state.'
$runRecord = Read-RStrictJsonFile -Path (Join-Path $inputRoot 'workflow-run.json') -MaximumBytes 1048576
$artifactResponse = Read-RStrictJsonFile -Path (Join-Path $inputRoot 'workflow-artifact.json') -MaximumBytes 1048576
$artifactList = @(Get-RProperty $artifactResponse 'artifacts' @())
$artifactRecord = if ($artifactList.Count -eq 1) { $artifactList[0] } else { $null }
$runPullRequests = @(Get-RProperty $runRecord 'pull_requests' @())
$runPullRequest = if ($runPullRequests.Count -eq 1) { $runPullRequests[0] } else { $null }
$runPrHead = [string](Get-RProperty (Get-RProperty $runPullRequest 'head') 'sha' '')
$runPrBase = [string](Get-RProperty (Get-RProperty $runPullRequest 'base') 'sha' '')
$apiConsistent = ([string](Get-RProperty $runRecord 'head_sha') -ceq [string]$manifest.targetHeadSha) -and
    ($runPrHead -ceq [string]$manifest.targetHeadSha) -and
    ($runPrBase -ceq [string]$manifest.baseSha) -and
    ((Get-RProperty $runRecord 'conclusion') -ceq 'success') -and
    ((Get-RProperty $runRecord 'status') -ceq 'completed') -and
    ([long](Get-RProperty $runRecord 'id' 0) -eq [long]$manifest.workflowRunId) -and
    ([long](Get-RProperty $artifactRecord 'id' 0) -eq [long]$manifest.artifactId) -and
    ([string](Get-RProperty $artifactRecord 'digest') -ceq ('sha256:' + $zipSha)) -and
    ([long](Get-RProperty (Get-RProperty $artifactRecord 'workflow_run') 'id' 0) -eq [long]$manifest.workflowRunId) -and
    ([string](Get-RProperty (Get-RProperty $artifactRecord 'workflow_run') 'head_sha') -ceq [string]$manifest.targetHeadSha)
if (-not $apiConsistent) { Add-RFinding -Id 'API-001' -Severity 'BLOCKER' -Message 'Staged workflow/artifact API metadata is inconsistent with the exact PR head, base or downloaded ZIP digest.' }
$artifactDisposition = 'REVISE'
if ($artifactValid -and $apiConsistent) { $artifactDisposition = 'ACCEPT' }
Add-RClaim -Id 'WINDOWS-CI-ARTIFACT' -Disposition $artifactDisposition -Evidence ("ZIP bytes SHA-256 " + $zipSha + '. JSON members parsed and candidate head binding checked.') -Limit 'This isolated run hashes staged bytes and checks staged API records. It does not independently call the GitHub API or Actions download endpoint.'

# 6. Explicit non-promotion of unrun standards, live API and product gates.
Add-RClaim -Id 'JSON-SCHEMA-2020-12-META' -Disposition 'DEFER' -Evidence 'Fail-closed keyword subset and adversarial behavior are reviewed.' -Limit 'Official JSON Schema 2020-12 meta-schema execution is NOT RUN.'
Add-RClaim -Id 'LIVE-GFX-RETRIEVAL' -Disposition 'DEFER' -Evidence 'Pinned graphics source bytes are compared to embedded snapshots.' -Limit 'Live HTTP API source re-fetch is not run.'
Add-RClaim -Id 'PRODUCT-RUNTIME-GPU' -Disposition 'EXCLUDE' -Evidence 'DGA-0.2 validates campaign structure and evidence contracts only.' -Limit 'Native executable, runtime, GPU/device and rendering qualification are outside this review.'
Add-RClaim -Id 'OWNER-DISPOSITION' -Disposition 'DEFER' -Evidence 'The reviewer does not synthesize owner acceptance.' -Limit 'The baseline and DGA-0.2 owner dispositions remain separate gates.'

$blockerCount = Get-RCount ($script:Findings | Where-Object { $_.severity -eq 'BLOCKER' })
$reviseCount = Get-RCount ($script:Claims | Where-Object { $_.disposition -eq 'REVISE' })
$deferCount = Get-RCount ($script:Claims | Where-Object { $_.disposition -eq 'DEFER' })
$testPassedValue = 0
$testFailedValue = -1
$testTotalValue = 0
$candidateHeadValue = ''
$reportValidValue = $false
$executionStateValue = 'UNKNOWN'
$acceptedMilestoneValue = -1
if ($membersPresent) {
    $testPassedValue = [int](Get-RProperty $summary 'passed' 0)
    $testFailedValue = [int](Get-RProperty $summary 'failed' -1)
    $testTotalValue = [int](Get-RProperty $summary 'total' 0)
    $candidateHeadValue = [string](Get-RProperty $summary 'candidateHeadSha' '')
    $reportValidValue = [bool](Get-RProperty $campaignReport 'valid' $false)
    $executionStateValue = [string](Get-RProperty $campaignReport 'executionState' 'UNKNOWN')
    $acceptedMilestoneValue = Get-RCount (Get-RProperty (Get-RProperty $campaignReport 'plan') 'acceptedMilestones' @())
}
$recommendation = 'ACCEPT'
if ($blockerCount -gt 0 -or $reviseCount -gt 0) { $recommendation = 'REVISE' }
elseif ($deferCount -gt 0) { $recommendation = 'DEFER' }

$review = [pscustomobject][ordered]@{
    schemaVersion='sharnou.dga-0-2r-review/1'
    reviewerImplementation=[pscustomobject][ordered]@{
        id='DGA-0.2R-DETERMINISTIC-AUDITOR'
        version='1.0.0'
        implementation='separate PowerShell implementation with no DGA-0.2 code reuse'
        sourceSha256=$reviewerSha256
        gitBlobSha1=$reviewerBlobSha1
        runtime=$PSVersionTable.PSVersion.ToString()
        mode='READ_ONLY_STATIC_AUDIT_AND_INPUT_BYTE_REVIEW'
    }
    target=[pscustomobject][ordered]@{
        repository=[string]$manifest.repository
        pullRequest=[int]$manifest.pullRequest
        headSha=$actualHead
        baseSha=[string]$manifest.baseSha
        mergeBaseSha=$actualMergeBase
        changedFiles=$actualChanged
        sourceBlobResults=@($blobResults.ToArray())
    }
    windowsEvidence=[pscustomobject][ordered]@{
        workflowRunId=[long]$manifest.workflowRunId
        artifactId=[long]$manifest.artifactId
        artifactSha256=$zipSha
        digestMatches=$zipDigestMatches
        members=@($memberHashes.ToArray())
        testPassed=$testPassedValue
        testFailed=$testFailedValue
        testTotal=$testTotalValue
        candidateHeadSha=$candidateHeadValue
        reportValid=$reportValidValue
        executionState=$executionStateValue
        acceptedMilestoneCount=$acceptedMilestoneValue
        apiMetadataConsistent=$apiConsistent
        independentlyDownloadedByReviewer=$false
    }
    independentChecks=[pscustomobject][ordered]@{
        strictJsonCorpus=$strictCorpus
        parsedCandidateFiles=@($astSummary.ToArray())
        campaignNodeCount=$nodes.Count
        dgaNodeCount=$dgaCount
        adapterCounts=$adapterCounts
        topologicalOrder=@($order.ToArray())
        gfxManifestGitBlobSha1=$manifestBlob
        gfxSchemaGitBlobSha1=$schemaBlob
    }
    claims=@($script:Claims.ToArray())
    findings=@($script:Findings.ToArray())
    technicalRecommendation=$recommendation
    ownerDisposition='PENDING_NOT_INFERRED'
    executionAuthorization='DISABLED'
    limitations=@(
        'No candidate PowerShell module, entry point or test suite was imported or executed by this reviewer.',
        'Actions ZIP and raw workflow artifact API records were staged as immutable inputs. Reviewer side API re-fetch and artifact download were not performed.',
        'Official JSON Schema 2020-12 meta-schema execution remains NOT RUN.',
        'No owner acceptance, GitHub APPROVE, merge, release or process-execution authorization is produced.'
    )
}
$reportPath = [System.IO.Path]::GetFullPath($env:DGA02R_REPORT_PATH)
$reportDirectory = [System.IO.Path]::GetDirectoryName($reportPath)
if (-not (Test-Path -LiteralPath $reportDirectory -PathType Container)) { [void][System.IO.Directory]::CreateDirectory($reportDirectory) }
$reportBytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes((ConvertTo-RCanonicalJson -Value $review) + [string][char]10)
[System.IO.File]::WriteAllBytes($reportPath,$reportBytes)
$reportSha = Get-RSha256 -Bytes $reportBytes
[System.IO.File]::WriteAllText($reportPath + '.sha256',$reportSha + '  ' + [System.IO.Path]::GetFileName($reportPath) + [string][char]10,(New-Object System.Text.UTF8Encoding($false)))
Write-Host "DGA-0.2R recommendation: $recommendation"
Write-Host "DGA-0.2R blockers=$blockerCount REVISE=$reviseCount DEFER=$deferCount"
Write-Host "DGA-0.2R report SHA-256: $reportSha"
if ($recommendation -eq 'REVISE') { exit 2 }
exit 0
)
    } finally {
        if ($null -ne $document) { $document.Dispose() }
    }
}
function Read-RStrictJsonFile {
    param([Parameter(Mandatory=$true)][string]$Path,[int]$MaximumBytes = 4194304)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Required input missing: $Path" }
    $file = Get-Item -LiteralPath $Path
    if ($file.Length -gt $MaximumBytes) { throw "Input exceeds byte limit: $Path" }
    return ,(Read-RStrictJsonBytes -Bytes ([System.IO.File]::ReadAllBytes($file.FullName)) -MaximumBytes $MaximumBytes -Label $file.Name)
}
function ConvertTo-RCanonicalJson {
    param([AllowNull()][object]$Value)
    if ($null -eq $Value) { return 'null' }
    if ($Value -is [string]) { return [System.Text.Json.JsonSerializer]::Serialize([string]$Value) }
    if ($Value -is [bool]) { if ($Value) { return 'true' } else { return 'false' } }
    if ($Value -is [System.Collections.IDictionary]) {
        $keys = [string[]]@($Value.Keys | ForEach-Object { [string]$_ })
        [Array]::Sort($keys,[System.StringComparer]::Ordinal)
        $members = New-Object System.Collections.ArrayList
        foreach ($key in $keys) {
            $quoted = [System.Text.Json.JsonSerializer]::Serialize($key)
            $encoded = ConvertTo-RCanonicalJson -Value $Value[$key]
            $null = $members.Add($quoted + ':' + $encoded)
        }
        return '{' + [string]::Join(',', [string[]]@($members.ToArray())) + '}'
    }
    if (($Value -is [System.Array]) -or ($Value -is [System.Collections.IList])) {
        $items = New-Object System.Collections.ArrayList
        foreach ($item in $Value) { $null = $items.Add((ConvertTo-RCanonicalJson -Value $item)) }
        return '[' + [string]::Join(',', [string[]]@($items.ToArray())) + ']'
    }
    if (($Value -is [byte]) -or ($Value -is [int16]) -or ($Value -is [int32]) -or ($Value -is [int64]) -or
        ($Value -is [uint16]) -or ($Value -is [uint32]) -or ($Value -is [uint64])) {
        return [System.Convert]::ToString($Value,[Globalization.CultureInfo]::InvariantCulture)
    }
    if ($Value -is [decimal]) { return $Value.ToString('G29',[Globalization.CultureInfo]::InvariantCulture) }
    if (($Value -is [single]) -or ($Value -is [double])) {
        $number = [double]$Value
        if ([double]::IsNaN($number) -or [double]::IsInfinity($number)) { throw 'Non-finite number is not JSON.' }
        return $number.ToString('R',[Globalization.CultureInfo]::InvariantCulture)
    }
    throw "Unsupported canonical JSON value type: $($Value.GetType().FullName)"
}
function Get-RGitBlobSha1 {
    param([Parameter(Mandatory=$true)][byte[]]$Bytes)
    $header = [System.Text.Encoding]::ASCII.GetBytes('blob ' + $Bytes.Length + [char]0)
    $payload = New-Object byte[] ($header.Length + $Bytes.Length)
    [Buffer]::BlockCopy($header,0,$payload,0,$header.Length)
    [Buffer]::BlockCopy($Bytes,0,$payload,$header.Length,$Bytes.Length)
    $sha = [System.Security.Cryptography.SHA1]::Create()
    try { return ([Convert]::ToHexString($sha.ComputeHash($payload))).ToLowerInvariant() }
    finally { $sha.Dispose() }
}
function Get-RSha256 {
    param([Parameter(Mandatory=$true)][byte[]]$Bytes)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return ([Convert]::ToHexString($sha.ComputeHash($Bytes))).ToLowerInvariant() }
    finally { $sha.Dispose() }
}
function Invoke-RGitReadOnly {
    param([string]$RepositoryRoot,[string[]]$Arguments)
    $output = & git -C $RepositoryRoot @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) { $argumentText = [string]::Join(' ',[string[]]$Arguments); throw ("Read-only Git query failed: git " + $argumentText + ": " + $output) }
    return ([string]::Join([string][char]10,[string[]]@($output))).Trim()
}
function Assert-RCondition {
    param([bool]$Condition,[string]$FindingId,[string]$Message)
    if (-not $Condition) { Add-RFinding -Id $FindingId -Severity 'BLOCKER' -Message $Message }
}
function Test-RStrictParserAdversarialCorpus {
    # Build JSON fixtures from Unicode code points so PowerShell parser quoting
    # cannot reinterpret embedded JSON quotes or separators.
    $jsonDuplicateExact = -join ([char[]](123,34,107,34,58,49,44,34,107,34,58,50,125))
    $jsonDuplicateEscaped = -join ([char[]](123,34,107,101,121,34,58,49,44,34,92,117,48,48,54,98,101,121,34,58,50,125))
    $jsonNestedDuplicate = -join ([char[]](123,34,111,117,116,101,114,34,58,123,34,118,34,58,49,44,34,118,34,58,50,125,125))
    $jsonComment = -join ([char[]](123,34,118,34,58,49,47,42,120,42,47,125))
    $jsonTrailingComma = -join ([char[]](123,34,118,34,58,49,44,125))
    $jsonCaseDistinct = -join ([char[]](123,34,65,34,58,49,44,34,97,34,58,50,125))
    $jsonNestedArrays = -join ([char[]](123,34,120,34,58,91,91,93,44,91,49,93,93,125))
    $tests = @(
        [pscustomobject]@{ name='duplicate exact key'; json=$jsonDuplicateExact; reject=$true },
        [pscustomobject]@{ name='duplicate escaped key'; json=$jsonDuplicateEscaped; reject=$true },
        [pscustomobject]@{ name='nested duplicate'; json=$jsonNestedDuplicate; reject=$true },
        [pscustomobject]@{ name='comment'; json=$jsonComment; reject=$true },
        [pscustomobject]@{ name='trailing comma'; json=$jsonTrailingComma; reject=$true },
        [pscustomobject]@{ name='case-distinct properties'; json=$jsonCaseDistinct; reject=$false },
        [pscustomobject]@{ name='empty array'; json='[]'; reject=$false },
        [pscustomobject]@{ name='singleton array'; json='[1]'; reject=$false },
        [pscustomobject]@{ name='multi array'; json='[1,2,3]'; reject=$false },
        [pscustomobject]@{ name='nested arrays'; json=$jsonNestedArrays; reject=$false }
    )
    $passed = 0
    $failed = New-Object System.Collections.ArrayList
    foreach ($test in $tests) {
        $caught = $false
        $value = $null
        try { $value = Read-RStrictJsonBytes -Bytes ([System.Text.Encoding]::UTF8.GetBytes($test.json)) -Label $test.name }
        catch { $caught = $true }
        if ($test.reject -eq $caught) { $passed++ } else { $null = $failed.Add($test.name) }
        if ($test.name -eq 'case-distinct properties' -and -not $caught) {
            if ($value.Count -ne 2 -or $value['A'] -ne 1 -or $value['a'] -ne 2) { $null = $failed.Add('case-distinct key preservation') }
        }
        if ($test.name -eq 'empty array' -and -not $caught -and $value.Count -ne 0) { $null = $failed.Add('empty array preservation') }
        if ($test.name -eq 'singleton array' -and -not $caught -and $value.Count -ne 1) { $null = $failed.Add('singleton array preservation') }
    }
    foreach ($pair in @(
        [pscustomobject]@{ name='malformed UTF-8'; bytes=[byte[]](0xC3,0x28) },
        [pscustomobject]@{ name='UTF-8 BOM'; bytes=[byte[]](0xEF,0xBB,0xBF,0x7B,0x7D) }
    )) {
        $rejected = $false
        try { $null = Read-RStrictJsonBytes -Bytes $pair.bytes } catch { $rejected = $true }
        if ($rejected) { $passed++ } else { $null = $failed.Add($pair.name) }
    }
    return [pscustomobject][ordered]@{ passed=$passed; failed=@($failed.ToArray()); total=($passed + $failed.Count) }
}

$inputRoot = [System.IO.Path]::GetFullPath($env:DGA02R_INPUT_ROOT)
$candidateRoot = [System.IO.Path]::GetFullPath($env:DGA02R_CANDIDATE_ROOT)
$gfxRoot = [System.IO.Path]::GetFullPath($env:DGA02R_GFX_ROOT)
$manifest = Read-RStrictJsonFile -Path (Join-Path $inputRoot 'review-inputs.json') -MaximumBytes 1048576
$reviewerPath = $MyInvocation.MyCommand.Path
$reviewerBytes = [System.IO.File]::ReadAllBytes($reviewerPath)
$reviewerSha256 = Get-RSha256 -Bytes $reviewerBytes
$reviewerBlobSha1 = Get-RGitBlobSha1 -Bytes $reviewerBytes

# 1. Blind-first source identity and byte hashing.
$actualHead = Invoke-RGitReadOnly -RepositoryRoot $candidateRoot -Arguments @('rev-parse','HEAD')
$actualMergeBase = Invoke-RGitReadOnly -RepositoryRoot $candidateRoot -Arguments @('merge-base',[string]$manifest.baseSha,[string]$manifest.targetHeadSha)
$changedText = Invoke-RGitReadOnly -RepositoryRoot $candidateRoot -Arguments @('diff','--name-only',([string]$manifest.baseSha + '...' + [string]$manifest.targetHeadSha))
$actualChanged = @($changedText -split ([string][char]10) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
$expectedChanged = @($manifest.expectedChangedFiles)
[Array]::Sort($actualChanged,[System.StringComparer]::Ordinal)
[Array]::Sort($expectedChanged,[System.StringComparer]::Ordinal)
Assert-RCondition ($actualHead -ceq [string]$manifest.targetHeadSha) 'SRC-001' "Checked-out HEAD $actualHead differs from pinned target $($manifest.targetHeadSha)."
Assert-RCondition ($actualMergeBase -ceq [string]$manifest.baseSha) 'SRC-002' "Merge base $actualMergeBase differs from pinned base $($manifest.baseSha)."
Assert-RCondition (([string]::Join([string][char]10,[string[]]$actualChanged)) -ceq ([string]::Join([string][char]10,[string[]]$expectedChanged))) 'SRC-003' 'Changed-file inventory differs from expected immutable PR file inventory.'

$blobResults = New-Object System.Collections.ArrayList
foreach ($record in $manifest.sourceBlobs) {
    $relative = [string]$record.path
    $filePath = Join-Path $candidateRoot ($relative.Replace('/',[System.IO.Path]::DirectorySeparatorChar))
    if (-not (Test-Path -LiteralPath $filePath -PathType Leaf)) {
        Add-RFinding -Id 'SRC-004' -Severity 'BLOCKER' -Message "Expected changed file absent: $relative"
        continue
    }
    $bytes = [System.IO.File]::ReadAllBytes($filePath)
    $blobSha = Get-RGitBlobSha1 -Bytes $bytes
    $sha256 = Get-RSha256 -Bytes $bytes
    $matches = ($blobSha -ceq [string]$record.gitBlobSha1)
    if (-not $matches) { Add-RFinding -Id 'SRC-005' -Severity 'BLOCKER' -Message "Git blob mismatch for ${relative}: expected $($record.gitBlobSha1), got $blobSha." }
    $null = $blobResults.Add([pscustomobject][ordered]@{
        path=$relative; gitBlobSha1=$blobSha; expectedGitBlobSha1=[string]$record.gitBlobSha1
        sha256=$sha256; byteLength=$bytes.Length; matches=$matches
    })
}
$sourceIdentityValid = ($actualHead -ceq [string]$manifest.targetHeadSha) -and
    ($actualMergeBase -ceq [string]$manifest.baseSha) -and
    (([string]::Join([string][char]10,[string[]]$actualChanged)) -ceq ([string]::Join([string][char]10,[string[]]$expectedChanged))) -and
    ((Get-RCount ($blobResults | Where-Object { -not $_.matches })) -eq 0) -and
    ($blobResults.Count -eq (Get-RCount (Get-RProperty $manifest 'sourceBlobs' @())))
$sourceDisposition = 'REVISE'
if ($sourceIdentityValid) { $sourceDisposition = 'ACCEPT' }
Add-RClaim -Id 'SRC-IDENTITY' -Disposition $sourceDisposition -Evidence 'Pinned head base merge-base paths and raw source blob hashes were reconstructed from file bytes.'

# 2. AST-only parse. No candidate file is imported or invoked.
$scriptFiles = @('Tools/DevAgent/EcosystemCampaign.psm1','Tools/DevAgent/Invoke-EcosystemCampaign.ps1','Tests/Test-EcosystemCampaign.ps1')
$forbiddenCommands = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($name in @('Start-Process','Invoke-Expression','Invoke-WebRequest','Invoke-RestMethod','Start-Job','Start-ThreadJob','Start-BitsTransfer','Add-Type')) { $null = $forbiddenCommands.Add($name) }
$syntaxValid = $true
$executionBoundaryValid = $true
$moduleText = ''
$testText = ''
$astSummary = New-Object System.Collections.ArrayList
foreach ($relative in $scriptFiles) {
    $full = Join-Path $candidateRoot ($relative.Replace('/',[System.IO.Path]::DirectorySeparatorChar))
    $text = [System.IO.File]::ReadAllText($full,(New-Object System.Text.UTF8Encoding($false,$true)))
    if ($relative -eq 'Tools/DevAgent/EcosystemCampaign.psm1') { $moduleText = $text }
    if ($relative -eq 'Tests/Test-EcosystemCampaign.ps1') { $testText = $text }
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($full,[ref]$tokens,[ref]$parseErrors)
    $parseErrorCount = Get-RCount $parseErrors
    if ($parseErrorCount -gt 0) {
        $syntaxValid = $false
        $parseMessage = ''
        foreach ($parseError in $parseErrors) {
            $parseMessage += [string]$parseError.Message
            $parseMessage += [string][char]10
        }
        Add-RFinding -Id 'PS-001' -Severity 'BLOCKER' -Message ("PowerShell syntax errors in " + $relative + ": " + $parseMessage)
    }
    $commands = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] },$true)
    foreach ($command in $commands) {
        $commandName = $command.GetCommandName()
        if ($null -ne $commandName -and $forbiddenCommands.Contains($commandName)) {
            $executionBoundaryValid = $false
            Add-RFinding -Id 'SEC-001' -Severity 'BLOCKER' -Message "Forbidden command '$commandName' in $relative at line $($command.Extent.StartLineNumber)."
        }
        if ($null -eq $commandName) {
            $executionBoundaryValid = $false
            Add-RFinding -Id 'SEC-002' -Severity 'DEFER' -Message "Dynamic command expression in $relative at line $($command.Extent.StartLineNumber)."
        }
    }
    $typeNodes = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.TypeExpressionAst] },$true)
    foreach ($typeNode in $typeNodes) {
        $typeName = [string]$typeNode.TypeName.FullName
        if ($typeName -match '(?i)(System\.Diagnostics\.Process|System\.Net\.|System\.Net\.Sockets|System\.Runtime\.InteropServices\.Marshal|Microsoft\.Win32\.SafeHandles)') {
            $executionBoundaryValid = $false
            Add-RFinding -Id 'SEC-003' -Severity 'BLOCKER' -Message "Restricted process/network/native type '$typeName' in $relative."
        }
    }
    $dynamicCount = Get-RCount ($commands | Where-Object { $null -eq $_.GetCommandName() })
    $null = $astSummary.Add([pscustomobject]@{ path=$relative; parseErrorCount=$parseErrorCount; commandCount=$commands.Count; dynamicCommandCount=$dynamicCount })
}
$syntaxDisposition = 'REVISE'
if ($syntaxValid) { $syntaxDisposition = 'ACCEPT' }
Add-RClaim -Id 'PS-SYNTAX' -Disposition $syntaxDisposition -Evidence 'Candidate PowerShell sources were parsed as AST data. No candidate source was imported or executed.'
$executionDisposition = 'REVISE'
if ($executionBoundaryValid) { $executionDisposition = 'ACCEPT' }
Add-RClaim -Id 'EXECUTION-BOUNDARY' -Disposition $executionDisposition -Evidence 'Command and type AST nodes were checked for process network job and native interop entry points.' -Limit 'Static AST inspection is not a proof against arbitrary obfuscated behavior.'

$strictSource = ($moduleText -match 'System\.Text\.Json\.JsonDocument') -and
    ($moduleText -match 'JsonCommentHandling\]::Disallow') -and
    ($moduleText -match 'AllowTrailingCommas\s*=\s*\$false') -and
    ($moduleText.Contains('UTF8Encoding($false, $true)') -or $moduleText.Contains('UTF8Encoding($false,$true)'))
$strictTests = ($testText -match 'duplicate exact JSON property') -and
    ($testText -match 'Unicode escape') -and
    ($testText -match 'case-distinct JSON member names') -and
    ($testText -match 'reject non-standard JSON comments') -and
    ($testText -match 'reject non-standard JSON trailing commas')
Assert-RCondition ($strictSource -and $strictTests) 'JSON-001' 'Strict JSON reader or duplicate/comment/trailing-comma adversarial tests are missing.'
$ordinalVocabulary = ($moduleText -match 'HashSet\[string\].*StringComparer\]::Ordinal') -and
    ($moduleText -match 'EcoSupportedSchemaKeywordSet\.Contains\(\[string\]\$key\)')
$caseKeywordFixture = ($testText -match "TYPE='string'") -and ($testText -match 'reject case-mismatched schema keywords')
Assert-RCondition ($ordinalVocabulary -and $caseKeywordFixture) 'SCH-001' 'Ordinal, case-sensitive fail-closed schema keyword set or its negative regression is missing.'
$strictCorpus = Test-RStrictParserAdversarialCorpus
$parserCorpusValid = ((Get-RCount (Get-RProperty $strictCorpus 'failed' @())) -eq 0 -and $strictCorpus.passed -eq $strictCorpus.total)
$strictDisposition = 'REVISE'
if ($parserCorpusValid -and $strictSource -and $strictTests) { $strictDisposition = 'ACCEPT' }
Add-RClaim -Id 'STRICT-JSON' -Disposition $strictDisposition -Evidence ("Independent strict-reader corpus: " + $strictCorpus.passed + '/' + $strictCorpus.total + ' passed. Separate parser implementation and negative fixtures.') -Limit 'Independent parser corpus does not import or execute the candidate DGA-0.2 parser.'

# 3. Independently reconstruct global milestone identities and dependency DAG.
$campaign = Read-RStrictJsonFile -Path (Join-Path $candidateRoot 'Projects/DevAgent/EcosystemCampaign.v1.json') -MaximumBytes 4194304
$campaignSchema = Read-RStrictJsonFile -Path (Join-Path $candidateRoot 'Schemas/DevAgent/EcosystemCampaign.v1.schema.json') -MaximumBytes 4194304
$nodes = New-Object System.Collections.ArrayList
foreach ($milestone in (Get-RProperty $campaign 'milestones' @())) {
    $null = $nodes.Add([pscustomobject]@{ id=[string](Get-RProperty $milestone 'id'); dependsOn=@(Get-RProperty $milestone 'dependsOn' @()); scope='DGA' })
}
$adapterCounts = @{}
foreach ($adapter in (Get-RProperty $campaign 'workloadAdapters' @())) {
    $adapterId = [string](Get-RProperty $adapter 'adapterId')
    $snapshot = Get-RProperty $adapter 'sourceManifestSnapshot'
    $milestones = if ($adapterId -ceq 'gfx-campaign-v1' -and $null -ne $snapshot) { @(Get-RProperty $snapshot 'milestones' @()) } else { @(Get-RProperty $adapter 'milestones' @()) }
    $adapterCounts[$adapterId] = $milestones.Count
    foreach ($milestone in $milestones) {
        $null = $nodes.Add([pscustomobject]@{ id=[string](Get-RProperty $milestone 'id'); dependsOn=@(Get-RProperty $milestone 'dependsOn' @()); scope=$adapterId })
    }
}
$nodeIndex = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
$indegree = [System.Collections.Generic.Dictionary[string,int]]::new([System.StringComparer]::Ordinal)
$outgoing = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
$dagValid = $true
foreach ($node in $nodes) {
    $id = [string]$node.id
    if ([string]::IsNullOrWhiteSpace($id) -or $nodeIndex.ContainsKey($id)) {
        $dagValid = $false
        Add-RFinding -Id 'DAG-001' -Severity 'BLOCKER' -Message "Empty or duplicate ordinal milestone ID '$id'."
        continue
    }
    $nodeIndex.Add($id,$node)
    $indegree.Add($id,0)
    $outgoing.Add($id,(New-Object System.Collections.ArrayList))
}
foreach ($node in $nodes) {
    $id = [string]$node.id
    if (-not $nodeIndex.ContainsKey($id)) { continue }
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($dependencyValue in @($node.dependsOn)) {
        $dependency = [string]$dependencyValue
        if (-not $seen.Add($dependency) -or $dependency -ceq $id -or -not $nodeIndex.ContainsKey($dependency)) {
            $dagValid = $false
            Add-RFinding -Id 'DAG-002' -Severity 'BLOCKER' -Message "Duplicate, self or dangling dependency '$id' -> '$dependency'."
            continue
        }
        $indegree[$id] = $indegree[$id] + 1
        $null = $outgoing[$dependency].Add($id)
    }
}
$ready = New-Object System.Collections.ArrayList
foreach ($key in $indegree.Keys) { if ($indegree[$key] -eq 0) { $null = $ready.Add($key) } }
$order = New-Object System.Collections.ArrayList
while ($ready.Count -gt 0) {
    $readyArray = [string[]]@($ready.ToArray())
    [Array]::Sort($readyArray,[System.StringComparer]::Ordinal)
    $current = $readyArray[0]
    $null = $ready.Remove($current)
    $null = $order.Add($current)
    foreach ($next in $outgoing[$current]) {
        $indegree[$next] = $indegree[$next] - 1
        if ($indegree[$next] -eq 0) { $null = $ready.Add($next) }
    }
}
if ($order.Count -ne $nodes.Count) {
    $dagValid = $false
    Add-RFinding -Id 'DAG-003' -Severity 'BLOCKER' -Message 'Independent Kahn topological sort did not consume all campaign nodes.'
}
$dgaCount = Get-RCount ($nodes | Where-Object { $_.scope -ceq 'DGA' })
$countsValid = ($nodes.Count -eq 34 -and $dgaCount -eq 11 -and $adapterCounts['gfx-campaign-v1'] -eq 11 -and
    $adapterCounts['pixel-art-engine-v1'] -eq 6 -and $adapterCounts['hybrid-25d-engine-v1'] -eq 6)
Assert-RCondition $countsValid 'DAG-004' 'Combined campaign node or workload adapter counts differ from the retained 34-node graph.'
$dagValid = $dagValid -and $countsValid
$dagDisposition = 'REVISE'
if ($dagValid) { $dagDisposition = 'ACCEPT' }
Add-RClaim -Id 'DAG-PLAN' -Disposition $dagDisposition -Evidence 'Independent ordinal DAG reconstruction completed and all 34 campaign nodes were ordered.'

# 4. Compare embedded GFX snapshot against immutable PR #43 source files.
$gfxAdapter = @((Get-RProperty $campaign 'workloadAdapters' @()) | Where-Object { (Get-RProperty $_ 'adapterId') -ceq 'gfx-campaign-v1' }) | Select-Object -First 1
$gfxManifestBytes = [System.IO.File]::ReadAllBytes((Join-Path $gfxRoot 'Projects/DevAgent/GfxCampaign.v1.json'))
$gfxSchemaBytes = [System.IO.File]::ReadAllBytes((Join-Path $gfxRoot 'Schemas/DevAgent/GfxCampaign.v1.schema.json'))
$gfxManifest = Read-RStrictJsonBytes -Bytes $gfxManifestBytes -MaximumBytes 4194304 -Label 'pinned GFX manifest'
$gfxSchema = Read-RStrictJsonBytes -Bytes $gfxSchemaBytes -MaximumBytes 4194304 -Label 'pinned GFX schema'
$embeddedManifest = Get-RProperty $gfxAdapter 'sourceManifestSnapshot'
$embeddedSchema = Get-RProperty $gfxAdapter 'sourceSchemaSnapshot'
$manifestBlob = Get-RGitBlobSha1 -Bytes $gfxManifestBytes
$schemaBlob = Get-RGitBlobSha1 -Bytes $gfxSchemaBytes
$gfxParity = ((ConvertTo-RCanonicalJson $gfxManifest) -ceq (ConvertTo-RCanonicalJson $embeddedManifest)) -and
    ((ConvertTo-RCanonicalJson $gfxSchema) -ceq (ConvertTo-RCanonicalJson $embeddedSchema)) -and
    ($manifestBlob -ceq [string](Get-RProperty $gfxAdapter 'sourceGitBlobSha')) -and
    ($schemaBlob -ceq [string](Get-RProperty $gfxAdapter 'sourceSchemaGitBlobSha')) -and
    ([string](Get-RProperty $gfxAdapter 'sourceHeadSha') -ceq [string]$manifest.gfxSourceHeadSha)
Assert-RCondition $gfxParity 'GFX-001' 'Embedded GFX manifest and schema do not match the immutable pinned source blob identities and bytes.'
$gfxDisposition = 'REVISE'
if ($gfxParity) { $gfxDisposition = 'ACCEPT' }
Add-RClaim -Id 'GFX-ADAPTER' -Disposition $gfxDisposition -Evidence ("Pinned GFX manifest blob " + $manifestBlob + ' and schema blob ' + $schemaBlob + ' were independently rehashed and compared.') -Limit 'Live network re-fetch is not performed by the isolated reviewer.'

# 5. Rehash actual staged ZIP bytes and inspect raw members.
$zipPath = Join-Path $inputRoot ([string]$manifest.artifactZipName)
$zipBytes = [System.IO.File]::ReadAllBytes($zipPath)
$zipSha = Get-RSha256 -Bytes $zipBytes
$zipDigestMatches = ($zipSha -ceq [string]$manifest.artifactSha256)
Assert-RCondition $zipDigestMatches 'ART-001' 'Actual ZIP bytes do not match pinned GitHub Actions artifact digest.'
$memoryStream = New-Object System.IO.MemoryStream(,$zipBytes)
$zip = [System.IO.Compression.ZipArchive]::new($memoryStream,[System.IO.Compression.ZipArchiveMode]::Read,$false)
$memberHashes = New-Object System.Collections.ArrayList
$memberDocuments = @{}
try {
    foreach ($entry in $zip.Entries) {
        $buffer = New-Object System.IO.MemoryStream
        $stream = $entry.Open()
        try { $stream.CopyTo($buffer) } finally { $stream.Dispose() }
        $memberBytes = $buffer.ToArray()
        $buffer.Dispose()
        $null = $memberHashes.Add([pscustomobject]@{ name=$entry.FullName; byteLength=$memberBytes.Length; sha256=(Get-RSha256 -Bytes $memberBytes) })
        if ($entry.FullName -match '\.json$') {
            $memberDocuments[$entry.FullName] = Read-RStrictJsonBytes -Bytes $memberBytes -MaximumBytes 4194304 -Label $entry.FullName
        }
    }
} finally {
    $zip.Dispose()
    $memoryStream.Dispose()
}
$summaryName = 'DGA-0.2-TestSummary.json'
$bundleName = 'DGA-0.2-TestEvidenceBundle.json'
$reportName = 'DGA-0.2-CampaignReport.json'
$membersPresent = $memberDocuments.ContainsKey($summaryName) -and $memberDocuments.ContainsKey($bundleName) -and $memberDocuments.ContainsKey($reportName)
$artifactValid = $false
$summary = $null
$campaignReport = $null
if ($membersPresent) {
    $summary = $memberDocuments[$summaryName]
    $campaignReport = $memberDocuments[$reportName]
    $plan = Get-RProperty $campaignReport 'plan'
    $acceptedCount = Get-RCount (Get-RProperty $plan 'acceptedMilestones' @())
    $artifactValid = $zipDigestMatches -and
        ([int](Get-RProperty $summary 'passed' -1) -gt 0) -and
        ([int](Get-RProperty $summary 'failed' -1) -eq 0) -and
        ([int](Get-RProperty $summary 'total' -1) -eq [int](Get-RProperty $summary 'passed' 0)) -and
        ((Get-RProperty $summary 'result') -ceq 'PASS') -and
        ((Get-RProperty $summary 'candidateHeadSha') -ceq [string]$manifest.targetHeadSha) -and
        ((Get-RProperty $campaignReport 'valid') -eq $true) -and
        ((Get-RProperty $campaignReport 'executionState') -ceq 'DISABLED') -and
        ($acceptedCount -eq 0)
}
Assert-RCondition $artifactValid 'ART-002' 'Artifact members or test/report fields do not bind to the exact candidate head and disabled execution state.'
$runRecord = Read-RStrictJsonFile -Path (Join-Path $inputRoot 'workflow-run.json') -MaximumBytes 1048576
$artifactResponse = Read-RStrictJsonFile -Path (Join-Path $inputRoot 'workflow-artifact.json') -MaximumBytes 1048576
$artifactList = @(Get-RProperty $artifactResponse 'artifacts' @())
$artifactRecord = if ($artifactList.Count -eq 1) { $artifactList[0] } else { $null }
$runPullRequests = @(Get-RProperty $runRecord 'pull_requests' @())
$runPullRequest = if ($runPullRequests.Count -eq 1) { $runPullRequests[0] } else { $null }
$runPrHead = [string](Get-RProperty (Get-RProperty $runPullRequest 'head') 'sha' '')
$runPrBase = [string](Get-RProperty (Get-RProperty $runPullRequest 'base') 'sha' '')
$apiConsistent = ([string](Get-RProperty $runRecord 'head_sha') -ceq [string]$manifest.targetHeadSha) -and
    ($runPrHead -ceq [string]$manifest.targetHeadSha) -and
    ($runPrBase -ceq [string]$manifest.baseSha) -and
    ((Get-RProperty $runRecord 'conclusion') -ceq 'success') -and
    ((Get-RProperty $runRecord 'status') -ceq 'completed') -and
    ([long](Get-RProperty $runRecord 'id' 0) -eq [long]$manifest.workflowRunId) -and
    ([long](Get-RProperty $artifactRecord 'id' 0) -eq [long]$manifest.artifactId) -and
    ([string](Get-RProperty $artifactRecord 'digest') -ceq ('sha256:' + $zipSha)) -and
    ([long](Get-RProperty (Get-RProperty $artifactRecord 'workflow_run') 'id' 0) -eq [long]$manifest.workflowRunId) -and
    ([string](Get-RProperty (Get-RProperty $artifactRecord 'workflow_run') 'head_sha') -ceq [string]$manifest.targetHeadSha)
if (-not $apiConsistent) { Add-RFinding -Id 'API-001' -Severity 'BLOCKER' -Message 'Staged workflow/artifact API metadata is inconsistent with the exact PR head, base or downloaded ZIP digest.' }
$artifactDisposition = 'REVISE'
if ($artifactValid -and $apiConsistent) { $artifactDisposition = 'ACCEPT' }
Add-RClaim -Id 'WINDOWS-CI-ARTIFACT' -Disposition $artifactDisposition -Evidence ("ZIP bytes SHA-256 " + $zipSha + '. JSON members parsed and candidate head binding checked.') -Limit 'This isolated run hashes staged bytes and checks staged API records. It does not independently call the GitHub API or Actions download endpoint.'

# 6. Explicit non-promotion of unrun standards, live API and product gates.
Add-RClaim -Id 'JSON-SCHEMA-2020-12-META' -Disposition 'DEFER' -Evidence 'Fail-closed keyword subset and adversarial behavior are reviewed.' -Limit 'Official JSON Schema 2020-12 meta-schema execution is NOT RUN.'
Add-RClaim -Id 'LIVE-GFX-RETRIEVAL' -Disposition 'DEFER' -Evidence 'Pinned graphics source bytes are compared to embedded snapshots.' -Limit 'Live HTTP API source re-fetch is not run.'
Add-RClaim -Id 'PRODUCT-RUNTIME-GPU' -Disposition 'EXCLUDE' -Evidence 'DGA-0.2 validates campaign structure and evidence contracts only.' -Limit 'Native executable, runtime, GPU/device and rendering qualification are outside this review.'
Add-RClaim -Id 'OWNER-DISPOSITION' -Disposition 'DEFER' -Evidence 'The reviewer does not synthesize owner acceptance.' -Limit 'The baseline and DGA-0.2 owner dispositions remain separate gates.'

$blockerCount = Get-RCount ($script:Findings | Where-Object { $_.severity -eq 'BLOCKER' })
$reviseCount = Get-RCount ($script:Claims | Where-Object { $_.disposition -eq 'REVISE' })
$deferCount = Get-RCount ($script:Claims | Where-Object { $_.disposition -eq 'DEFER' })
$testPassedValue = 0
$testFailedValue = -1
$testTotalValue = 0
$candidateHeadValue = ''
$reportValidValue = $false
$executionStateValue = 'UNKNOWN'
$acceptedMilestoneValue = -1
if ($membersPresent) {
    $testPassedValue = [int](Get-RProperty $summary 'passed' 0)
    $testFailedValue = [int](Get-RProperty $summary 'failed' -1)
    $testTotalValue = [int](Get-RProperty $summary 'total' 0)
    $candidateHeadValue = [string](Get-RProperty $summary 'candidateHeadSha' '')
    $reportValidValue = [bool](Get-RProperty $campaignReport 'valid' $false)
    $executionStateValue = [string](Get-RProperty $campaignReport 'executionState' 'UNKNOWN')
    $acceptedMilestoneValue = Get-RCount (Get-RProperty (Get-RProperty $campaignReport 'plan') 'acceptedMilestones' @())
}
$recommendation = 'ACCEPT'
if ($blockerCount -gt 0 -or $reviseCount -gt 0) { $recommendation = 'REVISE' }
elseif ($deferCount -gt 0) { $recommendation = 'DEFER' }

$review = [pscustomobject][ordered]@{
    schemaVersion='sharnou.dga-0-2r-review/1'
    reviewerImplementation=[pscustomobject][ordered]@{
        id='DGA-0.2R-DETERMINISTIC-AUDITOR'
        version='1.0.0'
        implementation='separate PowerShell implementation with no DGA-0.2 code reuse'
        sourceSha256=$reviewerSha256
        gitBlobSha1=$reviewerBlobSha1
        runtime=$PSVersionTable.PSVersion.ToString()
        mode='READ_ONLY_STATIC_AUDIT_AND_INPUT_BYTE_REVIEW'
    }
    target=[pscustomobject][ordered]@{
        repository=[string]$manifest.repository
        pullRequest=[int]$manifest.pullRequest
        headSha=$actualHead
        baseSha=[string]$manifest.baseSha
        mergeBaseSha=$actualMergeBase
        changedFiles=$actualChanged
        sourceBlobResults=@($blobResults.ToArray())
    }
    windowsEvidence=[pscustomobject][ordered]@{
        workflowRunId=[long]$manifest.workflowRunId
        artifactId=[long]$manifest.artifactId
        artifactSha256=$zipSha
        digestMatches=$zipDigestMatches
        members=@($memberHashes.ToArray())
        testPassed=$testPassedValue
        testFailed=$testFailedValue
        testTotal=$testTotalValue
        candidateHeadSha=$candidateHeadValue
        reportValid=$reportValidValue
        executionState=$executionStateValue
        acceptedMilestoneCount=$acceptedMilestoneValue
        apiMetadataConsistent=$apiConsistent
        independentlyDownloadedByReviewer=$false
    }
    independentChecks=[pscustomobject][ordered]@{
        strictJsonCorpus=$strictCorpus
        parsedCandidateFiles=@($astSummary.ToArray())
        campaignNodeCount=$nodes.Count
        dgaNodeCount=$dgaCount
        adapterCounts=$adapterCounts
        topologicalOrder=@($order.ToArray())
        gfxManifestGitBlobSha1=$manifestBlob
        gfxSchemaGitBlobSha1=$schemaBlob
    }
    claims=@($script:Claims.ToArray())
    findings=@($script:Findings.ToArray())
    technicalRecommendation=$recommendation
    ownerDisposition='PENDING_NOT_INFERRED'
    executionAuthorization='DISABLED'
    limitations=@(
        'No candidate PowerShell module, entry point or test suite was imported or executed by this reviewer.',
        'Actions ZIP and raw workflow artifact API records were staged as immutable inputs. Reviewer side API re-fetch and artifact download were not performed.',
        'Official JSON Schema 2020-12 meta-schema execution remains NOT RUN.',
        'No owner acceptance, GitHub APPROVE, merge, release or process-execution authorization is produced.'
    )
}
$reportPath = [System.IO.Path]::GetFullPath($env:DGA02R_REPORT_PATH)
$reportDirectory = [System.IO.Path]::GetDirectoryName($reportPath)
if (-not (Test-Path -LiteralPath $reportDirectory -PathType Container)) { [void][System.IO.Directory]::CreateDirectory($reportDirectory) }
$reportBytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes((ConvertTo-RCanonicalJson -Value $review) + [string][char]10)
[System.IO.File]::WriteAllBytes($reportPath,$reportBytes)
$reportSha = Get-RSha256 -Bytes $reportBytes
[System.IO.File]::WriteAllText($reportPath + '.sha256',$reportSha + '  ' + [System.IO.Path]::GetFileName($reportPath) + [string][char]10,(New-Object System.Text.UTF8Encoding($false)))
Write-Host "DGA-0.2R recommendation: $recommendation"
Write-Host "DGA-0.2R blockers=$blockerCount REVISE=$reviseCount DEFER=$deferCount"
Write-Host "DGA-0.2R report SHA-256: $reportSha"
if ($recommendation -eq 'REVISE') { exit 2 }
exit 0
