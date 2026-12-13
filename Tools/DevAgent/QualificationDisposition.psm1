Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Test-SqsHasProperty {
    param([AllowNull()][object] $InputObject, [string] $Name)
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

function Get-SqsProperty {
    param([AllowNull()][object] $InputObject, [string] $Name, [AllowNull()][object] $Default = $null)
    if ($null -eq $InputObject) { return $Default }
    if ($InputObject -is [System.Collections.IDictionary]) {
        foreach ($key in $InputObject.Keys) {
            if ([string]$key -ceq $Name) {
                $value = $InputObject[$key]
                if (($value -is [System.Array]) -or ($value -is [System.Collections.IList])) { return ,$value }
                return $value
            }
        }
        return $Default
    }
    foreach ($property in $InputObject.PSObject.Properties) {
        if ([string]$property.Name -ceq $Name) {
            $value = $property.Value
            if (($value -is [System.Array]) -or ($value -is [System.Collections.IList])) { return ,$value }
            return $value
        }
    }
    return $Default
}

function Get-SqsPropertyNames {
    param([AllowNull()][object] $InputObject)
    if ($null -eq $InputObject) { return @() }
    if ($InputObject -is [System.Collections.IDictionary]) { return @($InputObject.Keys | ForEach-Object { [string]$_ }) }
    return @($InputObject.PSObject.Properties | ForEach-Object { [string]$_.Name })
}

function Assert-SqsObject {
    param([object] $Value, [string] $Label, [string[]] $Allowed, [string[]] $Required)
    if (($Value -isnot [System.Collections.IDictionary]) -and ($Value -isnot [System.Management.Automation.PSCustomObject])) {
        throw "$Label must be a JSON object."
    }
    foreach ($name in (Get-SqsPropertyNames $Value)) {
        if ($Allowed -cnotcontains $name) { throw "$Label contains unsupported property '$name'." }
    }
    foreach ($name in $Required) {
        if (-not (Test-SqsHasProperty $Value $name)) { throw "$Label is missing required property '$name'." }
    }
}

function Assert-SqsString {
    param([AllowNull()][object] $Value, [string] $Label, [int] $MaximumLength = 512)
    if ($Value -isnot [string] -or [string]::IsNullOrWhiteSpace([string]$Value)) { throw "$Label must be a non-empty string." }
    if ([string]$Value -cne ([string]$Value).Trim()) { throw "$Label must not contain leading or trailing whitespace." }
    if (([string]$Value).Length -gt $MaximumLength) { throw "$Label exceeds its length limit." }
}

function Get-SqsOrdinalUniqueStrings {
    param([AllowNull()][object[]] $Values)
    $set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($value in $Values) {
        if ($value -is [string]) { $null = $set.Add([string]$value) }
    }
    $items = [string[]]@($set)
    [Array]::Sort($items, [System.StringComparer]::Ordinal)
    return ,$items
}

function Assert-SqsBoolean {
    param([AllowNull()][object] $Value, [string] $Label)
    if ($Value -isnot [bool]) { throw "$Label must be a JSON boolean." }
}

function Assert-SqsInteger {
    param([AllowNull()][object] $Value, [string] $Label, [int] $Minimum = 0, [int] $Maximum = 1000000)
    if (($Value -isnot [byte]) -and ($Value -isnot [int16]) -and ($Value -isnot [int32]) -and ($Value -isnot [int64])) {
        throw "$Label must be an integer."
    }
    if ([long]$Value -lt $Minimum -or [long]$Value -gt $Maximum) { throw "$Label is outside its permitted range." }
}

function Test-SqsSha256 {
    param([AllowNull()][object] $Value)
    return (($Value -is [string]) -and ([string]$Value -cmatch '^[0-9a-f]{64}$'))
}
function Test-SqsCommitSha {
    param([AllowNull()][object] $Value)
    return (($Value -is [string]) -and ([string]$Value -cmatch '^[0-9a-f]{40}$'))
}
function Assert-SqsSha256 {
    param([AllowNull()][object] $Value, [string] $Label)
    if (-not (Test-SqsSha256 $Value)) { throw "$Label must be a lowercase SHA-256 hex digest." }
}
function Assert-SqsCommitSha {
    param([AllowNull()][object] $Value, [string] $Label)
    if (-not (Test-SqsCommitSha $Value)) { throw "$Label must be a lowercase 40-character Git commit SHA." }
}

function ConvertTo-SqsCanonicalValue {
    param([AllowNull()][object] $Value, [int] $Depth = 0)
    if ($Depth -gt 64) { throw 'Canonical JSON nesting exceeds the configured limit.' }
    if ($null -eq $Value) { return $null }
    if (($Value -is [System.Collections.IDictionary]) -or ($Value -is [System.Management.Automation.PSCustomObject])) {
        $names = [string[]](Get-SqsPropertyNames $Value)
        [Array]::Sort($names, [System.StringComparer]::Ordinal)
        $ordered = [System.Collections.Specialized.OrderedDictionary]::new([System.StringComparer]::Ordinal)
        foreach ($name in $names) {
            $item = Get-SqsProperty $Value $name
            $ordered.Add($name, (ConvertTo-SqsCanonicalValue -Value $item -Depth ($Depth + 1)))
        }
        return $ordered
    }
    if (($Value -is [System.Array]) -or ($Value -is [System.Collections.IList])) {
        $items = New-Object System.Collections.ArrayList
        foreach ($item in $Value) { $null = $items.Add((ConvertTo-SqsCanonicalValue -Value $item -Depth ($Depth + 1))) }
        return ,($items.ToArray())
    }
    if (($Value -is [string]) -or ($Value -is [bool]) -or ($Value -is [byte]) -or
        ($Value -is [int16]) -or ($Value -is [int32]) -or ($Value -is [int64]) -or
        ($Value -is [uint16]) -or ($Value -is [uint32]) -or ($Value -is [uint64]) -or
        ($Value -is [decimal]) -or ($Value -is [double])) { return $Value }
    throw "Unsupported value type in canonical JSON: $($Value.GetType().FullName)."
}

function ConvertTo-SharnouCanonicalJson {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][AllowNull()][object] $Value)
    $canonical = ConvertTo-SqsCanonicalValue -Value $Value
    return ((ConvertTo-Json -InputObject $canonical -Depth 100 -Compress) + [string][char]10)
}

function Assert-SqsNoDuplicateJsonProperties {
    param([System.Text.Json.JsonElement] $Element, [string] $Path, [int] $Depth = 0)
    if ($Depth -gt 64) { throw "JSON nesting exceeds the configured limit at $Path." }
    if ($Element.ValueKind -eq [System.Text.Json.JsonValueKind]::Object) {
        $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        foreach ($property in $Element.EnumerateObject()) {
            $name = [string]$property.Name
            if (-not $seen.Add($name)) { throw "Duplicate JSON property '$name' at $Path." }
            $escaped = $name.Replace('~', '~0').Replace('/', '~1')
            Assert-SqsNoDuplicateJsonProperties -Element $property.Value -Path "$Path/$escaped" -Depth ($Depth + 1)
        }
    } elseif ($Element.ValueKind -eq [System.Text.Json.JsonValueKind]::Array) {
        $index = 0
        foreach ($item in $Element.EnumerateArray()) {
            Assert-SqsNoDuplicateJsonProperties -Element $item -Path "$Path[$index]" -Depth ($Depth + 1)
            $index++
        }
    }
}

function Read-SharnouQualificationJson {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string] $Path, [int] $MaximumBytes = 4194304)
    if ($MaximumBytes -lt 1 -or $MaximumBytes -gt 16777216) { throw 'MaximumBytes is outside the permitted range.' }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Qualification record not found: $Path" }
    $item = Get-Item -LiteralPath $Path
    if ($item.Length -gt $MaximumBytes) { throw 'Qualification record exceeds the configured byte limit.' }
    $bytes = [System.IO.File]::ReadAllBytes($item.FullName)
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        throw 'Qualification record must be UTF-8 without BOM.'
    }
    $utf8 = [System.Text.UTF8Encoding]::new($false, $true)
    try { $json = $utf8.GetString($bytes) } catch [System.Text.DecoderFallbackException] { throw 'Qualification record contains malformed UTF-8.' }
    $options = [System.Text.Json.JsonDocumentOptions]::new()
    $options.AllowTrailingCommas = $false
    $options.CommentHandling = [System.Text.Json.JsonCommentHandling]::Disallow
    $options.MaxDepth = 64
    $document = $null
    try {
        $document = [System.Text.Json.JsonDocument]::Parse($json, $options)
        if ($document.RootElement.ValueKind -ne [System.Text.Json.JsonValueKind]::Object) { throw 'Qualification record root must be a JSON object.' }
        Assert-SqsNoDuplicateJsonProperties -Element $document.RootElement -Path '$'
    } finally {
        if ($null -ne $document) { $document.Dispose() }
    }
    $record = ConvertFrom-Json -InputObject $json -AsHashtable -Depth 100 -NoEnumerate -ErrorAction Stop
    if ($record -isnot [System.Collections.IDictionary]) { throw 'Qualification record root must be a JSON object.' }
    return $record
}

function Get-SqsTrustedEvidenceState {
    param([object] $Evidence, [string] $TargetCommitSha, [string] $Verdict)
    if ($null -eq $Evidence) { return 'UNKNOWN' }
    Assert-SqsObject -Value $Evidence -Label 'criterion.evidence' -Allowed @('current','independentlyVerified','failureReproduced','targetCommitSha','evidenceSha256','rawEvidenceReferences','independentOracleStatus') -Required @('current','independentlyVerified','failureReproduced','targetCommitSha','evidenceSha256','rawEvidenceReferences','independentOracleStatus')
    foreach ($field in @('current','independentlyVerified','failureReproduced','targetCommitSha','evidenceSha256','rawEvidenceReferences','independentOracleStatus')) {
        if (-not (Test-SqsHasProperty $Evidence $field)) { return 'UNKNOWN' }
    }
    $current = Get-SqsProperty $Evidence 'current'
    $verified = Get-SqsProperty $Evidence 'independentlyVerified'
    Assert-SqsBoolean $current 'criterion.evidence.current'
    Assert-SqsBoolean $verified 'criterion.evidence.independentlyVerified'
    Assert-SqsBoolean (Get-SqsProperty $Evidence 'failureReproduced') 'criterion.evidence.failureReproduced'
    $boundHead = Get-SqsProperty $Evidence 'targetCommitSha'
    $digest = Get-SqsProperty $Evidence 'evidenceSha256'
    $references = Get-SqsProperty $Evidence 'rawEvidenceReferences'
    $oracle = Get-SqsProperty $Evidence 'independentOracleStatus'
    if (($current -isnot [bool]) -or ($verified -isnot [bool])) { return 'UNKNOWN' }
    if (-not $current -or -not $verified) { return 'UNKNOWN' }
    if ($boundHead -cne $TargetCommitSha -or -not (Test-SqsSha256 $digest)) { return 'UNKNOWN' }
    if (($references -isnot [System.Array]) -and ($references -isnot [System.Collections.IList])) { return 'UNKNOWN' }
    if (@($references).Count -lt 1) { return 'UNKNOWN' }
    foreach ($reference in $references) {
        if ($reference -isnot [string] -or [string]::IsNullOrWhiteSpace([string]$reference)) { return 'UNKNOWN' }
    }
    if ($oracle -cne 'PASS') { return 'UNKNOWN' }
    if ($Verdict -ceq 'FAIL') {
        $reproduced = Get-SqsProperty $Evidence 'failureReproduced' $false
        if ($reproduced -isnot [bool] -or -not $reproduced) { return 'UNKNOWN' }
        return 'PROVEN_FAIL'
    }
    if ($Verdict -ceq 'PASS') { return 'PASS' }
    return 'UNKNOWN'
}

function Resolve-SharnouQualificationDisposition {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][object] $QualificationRecord)

    Assert-SqsObject -Value $QualificationRecord -Label 'QualificationRecord' -Allowed @('schemaVersion','qualificationId','target','scope','criteria','predecessorDisposition','metaVerification','evidencePackage','independentReview') -Required @('schemaVersion','qualificationId','target','scope','criteria','predecessorDisposition','metaVerification','evidencePackage','independentReview')
    if ((Get-SqsProperty $QualificationRecord 'schemaVersion') -cne 'sharnou.devagent.qualification-record/1') { throw 'Unsupported qualification record schemaVersion.' }
    $qualificationId = Get-SqsProperty $QualificationRecord 'qualificationId'
    Assert-SqsString $qualificationId 'qualificationId' 160

    $target = Get-SqsProperty $QualificationRecord 'target'
    Assert-SqsObject -Value $target -Label 'target' -Allowed @('repository','branch','commitSha','treeSha') -Required @('repository','branch','commitSha','treeSha')
    $repository = Get-SqsProperty $target 'repository'
    $branch = Get-SqsProperty $target 'branch'
    $targetCommitSha = Get-SqsProperty $target 'commitSha'
    $targetTreeSha = Get-SqsProperty $target 'treeSha'
    Assert-SqsString $repository 'target.repository' 200
    if ($repository -cnotmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') { throw 'target.repository must use owner/repository form.' }
    Assert-SqsString $branch 'target.branch' 200
    Assert-SqsCommitSha $targetCommitSha 'target.commitSha'
    Assert-SqsCommitSha $targetTreeSha 'target.treeSha'

    $scope = Get-SqsProperty $QualificationRecord 'scope'
    Assert-SqsObject -Value $scope -Label 'scope' -Allowed @('frozen','requirementSetComplete','riskTier','scopeSha256','mandatoryRequirementCount','wholeUnitExclusion') -Required @('frozen','requirementSetComplete','riskTier','scopeSha256','mandatoryRequirementCount','wholeUnitExclusion')
    $frozen = Get-SqsProperty $scope 'frozen'
    $requirementSetComplete = Get-SqsProperty $scope 'requirementSetComplete'
    Assert-SqsBoolean $frozen 'scope.frozen'
    Assert-SqsBoolean $requirementSetComplete 'scope.requirementSetComplete'
    $riskTier = Get-SqsProperty $scope 'riskTier'
    if (@('R0','R1','R2','R3') -cnotcontains $riskTier) { throw 'scope.riskTier must be R0, R1, R2 or R3.' }
    Assert-SqsSha256 (Get-SqsProperty $scope 'scopeSha256') 'scope.scopeSha256'
    Assert-SqsInteger (Get-SqsProperty $scope 'mandatoryRequirementCount') 'scope.mandatoryRequirementCount' 0 100000
    $expectedMandatoryCount = [int](Get-SqsProperty $scope 'mandatoryRequirementCount')

    $criteriaValue = Get-SqsProperty $QualificationRecord 'criteria'
    if (($criteriaValue -isnot [System.Array]) -and ($criteriaValue -isnot [System.Collections.IList])) { throw 'criteria must be a JSON array.' }
    $criteria = @($criteriaValue)
    if ($criteria.Count -gt 10000) { throw 'criteria exceeds the configured item limit.' }
    $seenIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $inScopeMandatoryCount = 0
    $inScopeMandatoryPass = New-Object System.Collections.ArrayList
    $inScopeMandatoryFail = New-Object System.Collections.ArrayList
    $inScopeMandatoryUnknown = New-Object System.Collections.ArrayList
    $notApplicableIds = New-Object System.Collections.ArrayList
    $advisoryFindings = New-Object System.Collections.ArrayList
    $reasonCodes = New-Object System.Collections.ArrayList

    foreach ($criterion in $criteria) {
        Assert-SqsObject -Value $criterion -Label 'criterion' -Allowed @('requirementId','mandatory','applicability','verdict','severity','applicabilityRationale','evidence') -Required @('requirementId','mandatory','applicability','verdict','severity','evidence')
        $id = Get-SqsProperty $criterion 'requirementId'
        Assert-SqsString $id 'criterion.requirementId' 160
        if (-not $seenIds.Add([string]$id)) { throw "Duplicate requirementId '$id'." }
        $mandatory = Get-SqsProperty $criterion 'mandatory'
        Assert-SqsBoolean $mandatory "criterion[$id].mandatory"
        $applicability = Get-SqsProperty $criterion 'applicability'
        $verdict = Get-SqsProperty $criterion 'verdict'
        $severity = Get-SqsProperty $criterion 'severity'
        if (@('IN_SCOPE','NOT_APPLICABLE') -cnotcontains $applicability) { throw "Invalid applicability for criterion '$id'." }
        if (@('PASS','FAIL','UNKNOWN','NOT_APPLICABLE') -cnotcontains $verdict) { throw "Invalid verdict for criterion '$id'." }
        if (@('LOW','MEDIUM','HIGH','CRITICAL') -cnotcontains $severity) { throw "Invalid severity for criterion '$id'." }
        if (($severity -ceq 'CRITICAL') -and -not $mandatory) { throw "Critical criterion '$id' must be mandatory." }

        if ($applicability -ceq 'NOT_APPLICABLE') {
            if ($verdict -cne 'NOT_APPLICABLE') { throw "Out-of-scope criterion '$id' must use NOT_APPLICABLE verdict." }
            Assert-SqsString (Get-SqsProperty $criterion 'applicabilityRationale') "criterion[$id].applicabilityRationale" 1000
            $null = $notApplicableIds.Add([string]$id)
            continue
        }
        if ($verdict -ceq 'NOT_APPLICABLE') { throw "In-scope criterion '$id' cannot use NOT_APPLICABLE verdict." }

        if ($mandatory) {
            $inScopeMandatoryCount++
            $evidence = Get-SqsProperty $criterion 'evidence'
            $evidenceState = Get-SqsTrustedEvidenceState -Evidence $evidence -TargetCommitSha $targetCommitSha -Verdict $verdict
            if ($verdict -ceq 'PASS' -and $evidenceState -ceq 'PASS') {
                $null = $inScopeMandatoryPass.Add([string]$id)
            } elseif ($verdict -ceq 'FAIL' -and $evidenceState -ceq 'PROVEN_FAIL') {
                $null = $inScopeMandatoryFail.Add([string]$id)
            } else {
                $null = $inScopeMandatoryUnknown.Add([string]$id)
                $null = $reasonCodes.Add("CRITERION_UNKNOWN:$id")
            }
        } elseif ($verdict -ceq 'FAIL') {
            $evidence = Get-SqsProperty $criterion 'evidence'
            $evidenceState = Get-SqsTrustedEvidenceState -Evidence $evidence -TargetCommitSha $targetCommitSha -Verdict $verdict
            if ($evidenceState -ceq 'PROVEN_FAIL') { $null = $advisoryFindings.Add([string]$id) }
        }
    }

    $wholeUnitExclusion = Get-SqsProperty $scope 'wholeUnitExclusion'
    Assert-SqsObject -Value $wholeUnitExclusion -Label 'scope.wholeUnitExclusion' -Allowed @('proven','reasonCode','rationale','canonicalReference','proofTargetCommitSha','proofSha256','proofReferences','independentlyVerified') -Required @('proven','reasonCode','rationale','canonicalReference','proofTargetCommitSha','proofSha256','proofReferences','independentlyVerified')
    $exclusionProven = Get-SqsProperty $wholeUnitExclusion 'proven'
    Assert-SqsBoolean $exclusionProven 'scope.wholeUnitExclusion.proven'
    $exclusionCode = Get-SqsProperty $wholeUnitExclusion 'reasonCode'
    $exclusionRationale = Get-SqsProperty $wholeUnitExclusion 'rationale'
    $canonicalReference = Get-SqsProperty $wholeUnitExclusion 'canonicalReference'
    if ($exclusionProven) {
        if (@('OUT_OF_SCOPE','SUPERSEDED_DUPLICATE','DUPLICATE') -cnotcontains $exclusionCode) { throw 'A proven whole-unit exclusion requires OUT_OF_SCOPE, SUPERSEDED_DUPLICATE or DUPLICATE.' }
        Assert-SqsString $exclusionRationale 'scope.wholeUnitExclusion.rationale' 2000
        Assert-SqsCommitSha (Get-SqsProperty $wholeUnitExclusion 'proofTargetCommitSha') 'scope.wholeUnitExclusion.proofTargetCommitSha'
        Assert-SqsSha256 (Get-SqsProperty $wholeUnitExclusion 'proofSha256') 'scope.wholeUnitExclusion.proofSha256'
        Assert-SqsBoolean (Get-SqsProperty $wholeUnitExclusion 'independentlyVerified') 'scope.wholeUnitExclusion.independentlyVerified'
        $proofReferences = Get-SqsProperty $wholeUnitExclusion 'proofReferences'
        if (($proofReferences -isnot [System.Array]) -and ($proofReferences -isnot [System.Collections.IList])) { throw 'Whole-unit exclusion proofReferences must be an array.' }
        if (@($proofReferences).Count -lt 1) { throw 'Whole-unit exclusion requires at least one proof reference.' }
        foreach ($proofReference in $proofReferences) { Assert-SqsString $proofReference 'scope.wholeUnitExclusion.proofReferences[]' 1000 }
        if (-not (Get-SqsProperty $wholeUnitExclusion 'independentlyVerified') -or
            (Get-SqsProperty $wholeUnitExclusion 'proofTargetCommitSha') -cne $targetCommitSha) {
            throw 'Whole-unit exclusion proof must be independently verified and bound to the exact target commit.'
        }
        if ($exclusionCode -cne 'OUT_OF_SCOPE') {
            Assert-SqsString $canonicalReference 'scope.wholeUnitExclusion.canonicalReference' 1000
            if ($canonicalReference -cnotmatch '^https://github\\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/(issues|pull)/[1-9][0-9]*$') {
                throw 'Duplicate canonicalReference must identify a GitHub issue or pull request.'
            }
        }
    } elseif ($exclusionCode -cne 'NONE') {
        throw 'Unproven whole-unit exclusion must use reasonCode NONE.'
    }

    $meta = Get-SqsProperty $QualificationRecord 'metaVerification'
    Assert-SqsObject -Value $meta -Label 'metaVerification' -Allowed @('owner','verdict','requiredTestCount','passedTestCount','criticalMutantCount','detectedCriticalMutantCount','independentMethodCount','targetCommitSha','reportSha256','independentlyVerified') -Required @('owner','verdict','requiredTestCount','passedTestCount','criticalMutantCount','detectedCriticalMutantCount','independentMethodCount','targetCommitSha','reportSha256','independentlyVerified')
    $metaOwner = Get-SqsProperty $meta 'owner'
    $metaVerdict = Get-SqsProperty $meta 'verdict'
    if (@('QUALIFICATION_UNIT','EXTERNAL') -cnotcontains $metaOwner) { throw 'metaVerification.owner is invalid.' }
    if (@('PASS','FAIL','UNKNOWN') -cnotcontains $metaVerdict) { throw 'metaVerification.verdict is invalid.' }
    foreach ($field in @('requiredTestCount','passedTestCount','criticalMutantCount','detectedCriticalMutantCount','independentMethodCount')) {
        Assert-SqsInteger (Get-SqsProperty $meta $field) "metaVerification.$field" 0 100000
    }
    Assert-SqsCommitSha (Get-SqsProperty $meta 'targetCommitSha') 'metaVerification.targetCommitSha'
    Assert-SqsSha256 (Get-SqsProperty $meta 'reportSha256') 'metaVerification.reportSha256'
    Assert-SqsBoolean (Get-SqsProperty $meta 'independentlyVerified') 'metaVerification.independentlyVerified'
    $metaTrusted = ((Get-SqsProperty $meta 'targetCommitSha') -ceq $targetCommitSha -and (Get-SqsProperty $meta 'independentlyVerified'))
    $requiredMetaTests = [int](Get-SqsProperty $meta 'requiredTestCount')
    $passedMetaTests = [int](Get-SqsProperty $meta 'passedTestCount')
    $criticalMutants = [int](Get-SqsProperty $meta 'criticalMutantCount')
    $detectedMutants = [int](Get-SqsProperty $meta 'detectedCriticalMutantCount')
    $independentMethods = [int](Get-SqsProperty $meta 'independentMethodCount')
    $requiredMethods = if ($riskTier -ceq 'R3') { 2 } else { 1 }
    $metaComplete = ($requiredMetaTests -gt 0 -and $passedMetaTests -eq $requiredMetaTests -and $criticalMutants -gt 0 -and $detectedMutants -eq $criticalMutants -and $independentMethods -ge $requiredMethods)

    $evidencePackage = Get-SqsProperty $QualificationRecord 'evidencePackage'
    Assert-SqsObject -Value $evidencePackage -Label 'evidencePackage' -Allowed @('status','targetCommitSha','archiveSha256','independentlyVerified','unexplainedCriticalDiscrepancies') -Required @('status','targetCommitSha','archiveSha256','independentlyVerified','unexplainedCriticalDiscrepancies')
    $packageStatus = Get-SqsProperty $evidencePackage 'status'
    if (@('VERIFIED','FAILED','UNKNOWN') -cnotcontains $packageStatus) { throw 'evidencePackage.status is invalid.' }
    Assert-SqsCommitSha (Get-SqsProperty $evidencePackage 'targetCommitSha') 'evidencePackage.targetCommitSha'
    Assert-SqsSha256 (Get-SqsProperty $evidencePackage 'archiveSha256') 'evidencePackage.archiveSha256'
    Assert-SqsBoolean (Get-SqsProperty $evidencePackage 'independentlyVerified') 'evidencePackage.independentlyVerified'
    Assert-SqsInteger (Get-SqsProperty $evidencePackage 'unexplainedCriticalDiscrepancies') 'evidencePackage.unexplainedCriticalDiscrepancies' 0 100000
    $criticalDiscrepancies = [int](Get-SqsProperty $evidencePackage 'unexplainedCriticalDiscrepancies')
    $packageTrusted = ((Get-SqsProperty $evidencePackage 'targetCommitSha') -ceq $targetCommitSha -and (Get-SqsProperty $evidencePackage 'independentlyVerified'))

    $review = Get-SqsProperty $QualificationRecord 'independentReview'
    Assert-SqsObject -Value $review -Label 'independentReview' -Allowed @('status','targetCommitSha','reportSha256','independentlyVerified') -Required @('status','targetCommitSha','reportSha256','independentlyVerified')
    $reviewStatus = Get-SqsProperty $review 'status'
    if (@('ACCEPTED','REVISE','UNKNOWN') -cnotcontains $reviewStatus) { throw 'independentReview.status is invalid.' }
    Assert-SqsCommitSha (Get-SqsProperty $review 'targetCommitSha') 'independentReview.targetCommitSha'
    Assert-SqsSha256 (Get-SqsProperty $review 'reportSha256') 'independentReview.reportSha256'
    Assert-SqsBoolean (Get-SqsProperty $review 'independentlyVerified') 'independentReview.independentlyVerified'
    $reviewTrusted = ((Get-SqsProperty $review 'targetCommitSha') -ceq $targetCommitSha -and (Get-SqsProperty $review 'independentlyVerified'))

    $predecessorDisposition = Get-SqsProperty $QualificationRecord 'predecessorDisposition'
    if (@('ALL_ACCEPTED','NOT_ACCEPTED','UNKNOWN') -cnotcontains $predecessorDisposition) { throw 'predecessorDisposition is invalid.' }

    $scopeReady = ($frozen -and $requirementSetComplete -and ($inScopeMandatoryCount -eq $expectedMandatoryCount))
    $allCriteriaNotApplicable = ($criteria.Count -gt 0 -and $notApplicableIds.Count -eq $criteria.Count)
    if ($scopeReady -and $allCriteriaNotApplicable -and $exclusionProven -and $inScopeMandatoryFail.Count -eq 0 -and $inScopeMandatoryUnknown.Count -eq 0) {
        $digestInput = ConvertTo-SharnouCanonicalJson $QualificationRecord
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try { $inputDigest = ([BitConverter]::ToString($sha.ComputeHash([System.Text.UTF8Encoding]::new($false).GetBytes($digestInput)))).Replace('-','').ToLowerInvariant() }
        finally { $sha.Dispose() }
        return [pscustomobject][ordered]@{
            schemaVersion = 'sharnou.devagent.qualification-disposition/1'
            policyVersion = 'SQS-1.1'
            qualificationId = [string]$qualificationId
            target = [pscustomobject][ordered]@{ repository=$repository; branch=$branch; commitSha=$targetCommitSha; treeSha=$targetTreeSha }
            riskTier = $riskTier
            disposition = 'EXCLUDE'
            reasonCodes = @('WHOLE_UNIT_SCOPE_EXCLUSION_PROVEN')
            passedRequirementIds = @()
            failedRequirementIds = @()
            unknownRequirementIds = @()
            notApplicableRequirementIds = @($notApplicableIds.ToArray())
            advisoryFindingIds = @()
            nextActions = @('PRESERVE_AUDIT_HISTORY','LINK_CANONICAL_OWNER_OR_SCOPE_RATIONALE')
            inputRecordSha256 = $inputDigest
            executionAuthorization = 'DISABLED'
            sideEffects = 'NONE'
        }
    }

    $reviserReasons = New-Object System.Collections.ArrayList
    $deferReasons = New-Object System.Collections.ArrayList
    if ($inScopeMandatoryFail.Count -gt 0) { $null = $reviserReasons.Add('PROVEN_MANDATORY_REQUIREMENT_FAILURE') }
    if ($criticalDiscrepancies -gt 0 -and $packageTrusted) { $null = $reviserReasons.Add('UNEXPLAINED_CRITICAL_EVIDENCE_DISCREPANCY') }

    if ($metaVerdict -ceq 'FAIL' -and $metaTrusted) {
        if ($metaOwner -ceq 'QUALIFICATION_UNIT') { $null = $reviserReasons.Add('QUALIFICATION_VERIFIER_FAILED_ITS_OWN_META_TESTS') }
        else { $null = $deferReasons.Add('EXTERNAL_VERIFIER_NOT_QUALIFIED') }
    } elseif ($metaVerdict -ceq 'PASS') {
        if (-not $metaTrusted -or -not $metaComplete) {
            if ($metaOwner -ceq 'QUALIFICATION_UNIT' -and $metaTrusted) { $null = $reviserReasons.Add('QUALIFICATION_VERIFIER_META_TEST_INVARIANT_FAILED') }
            else { $null = $deferReasons.Add('VERIFIER_META_EVIDENCE_INCOMPLETE_OR_STALE') }
        }
    } else {
        $null = $deferReasons.Add('VERIFIER_META_TESTS_UNKNOWN')
    }

    if ($packageStatus -ceq 'FAILED' -and $packageTrusted) {
        $null = $reviserReasons.Add('EVIDENCE_PACKAGE_INTEGRITY_FAILURE')
    } elseif ($packageStatus -cne 'VERIFIED' -or -not $packageTrusted) {
        $null = $deferReasons.Add('EVIDENCE_PACKAGE_NOT_INDEPENDENTLY_VERIFIED')
    }
    if ($reviewStatus -ceq 'REVISE' -and $reviewTrusted) {
        $null = $reviserReasons.Add('INDEPENDENT_REVIEW_FOUND_IN_SCOPE_DEFECT')
    } elseif ($reviewStatus -cne 'ACCEPTED' -or -not $reviewTrusted) {
        $null = $deferReasons.Add('INDEPENDENT_REVIEW_MISSING_STALE_OR_UNVERIFIED')
    }
    if ($predecessorDisposition -cne 'ALL_ACCEPTED') { $null = $deferReasons.Add('PREDECESSOR_GATES_NOT_ACCEPTED') }
    if (-not $scopeReady) { $null = $deferReasons.Add('SCOPE_OR_REQUIREMENT_MAPPING_INCOMPLETE') }
    if ($inScopeMandatoryCount -eq 0) { $null = $deferReasons.Add('NO_APPLICABLE_MANDATORY_REQUIREMENTS') }
    if ($inScopeMandatoryUnknown.Count -gt 0) { $null = $deferReasons.Add('MANDATORY_REQUIREMENT_EVIDENCE_UNKNOWN') }

    $disposition = 'DEFER'
    $nextActions = @('PRESERVE_ADVANCED_STATUS','RECORD_REACTIVATION_TRIGGER','RETRY_ON_QUALIFYING_EVIDENCE_CHANGE')
    $reasons = New-Object System.Collections.ArrayList
    foreach ($reason in $reviserReasons) { $null = $reasons.Add([string]$reason) }
    foreach ($reason in $deferReasons) { $null = $reasons.Add([string]$reason) }

    if ($reviserReasons.Count -gt 0) {
        $disposition = 'REVISE'
        $nextActions = @('PRESERVE_FAILURE_EVIDENCE','REPAIR_EXISTING_CANDIDATE','ADD_FAILING_REGRESSION','RERUN_IMPACTED_QUALIFICATION')
    } elseif ($deferReasons.Count -eq 0) {
        if ($inScopeMandatoryPass.Count -eq $inScopeMandatoryCount) {
            $disposition = 'ACCEPT'
            $nextActions = @('WRITE_TECHNICAL_ACCEPTANCE_RECORD','UPDATE_ACCEPTANCE_REGISTER','REMOVE_QUALIFIED_CANDIDATE_FROM_ADVANCED','KEEP_MERGE_RELEASE_DEPLOY_DISABLED')
            $null = $reasons.Add('ALL_MANDATORY_REQUIREMENTS_AND_META_GATES_PASSED')
        } else {
            $disposition = 'DEFER'
            $null = $reasons.Add('MANDATORY_PASS_SET_INCOMPLETE')
        }
    }

    $digestInput = ConvertTo-SharnouCanonicalJson $QualificationRecord
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $inputDigest = ([BitConverter]::ToString($sha.ComputeHash([System.Text.UTF8Encoding]::new($false).GetBytes($digestInput)))).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }

    return [pscustomobject][ordered]@{
        schemaVersion = 'sharnou.devagent.qualification-disposition/1'
        policyVersion = 'SQS-1.1'
        qualificationId = [string]$qualificationId
        target = [pscustomobject][ordered]@{ repository=$repository; branch=$branch; commitSha=$targetCommitSha; treeSha=$targetTreeSha }
        riskTier = $riskTier
        disposition = $disposition
        reasonCodes = Get-SqsOrdinalUniqueStrings -Values @($reasons.ToArray())
        passedRequirementIds = Get-SqsOrdinalUniqueStrings -Values @($inScopeMandatoryPass.ToArray())
        failedRequirementIds = Get-SqsOrdinalUniqueStrings -Values @($inScopeMandatoryFail.ToArray())
        unknownRequirementIds = Get-SqsOrdinalUniqueStrings -Values @($inScopeMandatoryUnknown.ToArray())
        notApplicableRequirementIds = Get-SqsOrdinalUniqueStrings -Values @($notApplicableIds.ToArray())
        advisoryFindingIds = Get-SqsOrdinalUniqueStrings -Values @($advisoryFindings.ToArray())
        nextActions = $nextActions
        inputRecordSha256 = $inputDigest
        executionAuthorization = 'DISABLED'
        sideEffects = 'NONE'
    }
}

Export-ModuleMember -Function Resolve-SharnouQualificationDisposition,ConvertTo-SharnouCanonicalJson,Read-SharnouQualificationJson
) {
                throw 'Duplicate canonicalReference must identify a GitHub issue or pull request.'
            }
        }
    } elseif ($exclusionCode -cne 'NONE') {
        throw 'Unproven whole-unit exclusion must use reasonCode NONE.'
    }

    $meta = Get-SqsProperty $QualificationRecord 'metaVerification'
    Assert-SqsObject -Value $meta -Label 'metaVerification' -Allowed @('owner','verdict','requiredTestCount','passedTestCount','criticalMutantCount','detectedCriticalMutantCount','independentMethodCount','targetCommitSha','reportSha256','independentlyVerified') -Required @('owner','verdict','requiredTestCount','passedTestCount','criticalMutantCount','detectedCriticalMutantCount','independentMethodCount','targetCommitSha','reportSha256','independentlyVerified')
    $metaOwner = Get-SqsProperty $meta 'owner'
    $metaVerdict = Get-SqsProperty $meta 'verdict'
    if (@('QUALIFICATION_UNIT','EXTERNAL') -cnotcontains $metaOwner) { throw 'metaVerification.owner is invalid.' }
    if (@('PASS','FAIL','UNKNOWN') -cnotcontains $metaVerdict) { throw 'metaVerification.verdict is invalid.' }
    foreach ($field in @('requiredTestCount','passedTestCount','criticalMutantCount','detectedCriticalMutantCount','independentMethodCount')) {
        Assert-SqsInteger (Get-SqsProperty $meta $field) "metaVerification.$field" 0 100000
    }
    Assert-SqsCommitSha (Get-SqsProperty $meta 'targetCommitSha') 'metaVerification.targetCommitSha'
    Assert-SqsSha256 (Get-SqsProperty $meta 'reportSha256') 'metaVerification.reportSha256'
    Assert-SqsBoolean (Get-SqsProperty $meta 'independentlyVerified') 'metaVerification.independentlyVerified'
    $metaTrusted = ((Get-SqsProperty $meta 'targetCommitSha') -ceq $targetCommitSha -and (Get-SqsProperty $meta 'independentlyVerified'))
    $requiredMetaTests = [int](Get-SqsProperty $meta 'requiredTestCount')
    $passedMetaTests = [int](Get-SqsProperty $meta 'passedTestCount')
    $criticalMutants = [int](Get-SqsProperty $meta 'criticalMutantCount')
    $detectedMutants = [int](Get-SqsProperty $meta 'detectedCriticalMutantCount')
    $independentMethods = [int](Get-SqsProperty $meta 'independentMethodCount')
    $requiredMethods = if ($riskTier -ceq 'R3') { 2 } else { 1 }
    $metaComplete = ($requiredMetaTests -gt 0 -and $passedMetaTests -eq $requiredMetaTests -and $criticalMutants -gt 0 -and $detectedMutants -eq $criticalMutants -and $independentMethods -ge $requiredMethods)

    $evidencePackage = Get-SqsProperty $QualificationRecord 'evidencePackage'
    Assert-SqsObject -Value $evidencePackage -Label 'evidencePackage' -Allowed @('status','targetCommitSha','archiveSha256','independentlyVerified','unexplainedCriticalDiscrepancies') -Required @('status','targetCommitSha','archiveSha256','independentlyVerified','unexplainedCriticalDiscrepancies')
    $packageStatus = Get-SqsProperty $evidencePackage 'status'
    if (@('VERIFIED','FAILED','UNKNOWN') -cnotcontains $packageStatus) { throw 'evidencePackage.status is invalid.' }
    Assert-SqsCommitSha (Get-SqsProperty $evidencePackage 'targetCommitSha') 'evidencePackage.targetCommitSha'
    Assert-SqsSha256 (Get-SqsProperty $evidencePackage 'archiveSha256') 'evidencePackage.archiveSha256'
    Assert-SqsBoolean (Get-SqsProperty $evidencePackage 'independentlyVerified') 'evidencePackage.independentlyVerified'
    Assert-SqsInteger (Get-SqsProperty $evidencePackage 'unexplainedCriticalDiscrepancies') 'evidencePackage.unexplainedCriticalDiscrepancies' 0 100000
    $criticalDiscrepancies = [int](Get-SqsProperty $evidencePackage 'unexplainedCriticalDiscrepancies')
    $packageTrusted = ((Get-SqsProperty $evidencePackage 'targetCommitSha') -ceq $targetCommitSha -and (Get-SqsProperty $evidencePackage 'independentlyVerified'))

    $review = Get-SqsProperty $QualificationRecord 'independentReview'
    Assert-SqsObject -Value $review -Label 'independentReview' -Allowed @('status','targetCommitSha','reportSha256','independentlyVerified') -Required @('status','targetCommitSha','reportSha256','independentlyVerified')
    $reviewStatus = Get-SqsProperty $review 'status'
    if (@('ACCEPTED','REVISE','UNKNOWN') -cnotcontains $reviewStatus) { throw 'independentReview.status is invalid.' }
    Assert-SqsCommitSha (Get-SqsProperty $review 'targetCommitSha') 'independentReview.targetCommitSha'
    Assert-SqsSha256 (Get-SqsProperty $review 'reportSha256') 'independentReview.reportSha256'
    Assert-SqsBoolean (Get-SqsProperty $review 'independentlyVerified') 'independentReview.independentlyVerified'
    $reviewTrusted = ((Get-SqsProperty $review 'targetCommitSha') -ceq $targetCommitSha -and (Get-SqsProperty $review 'independentlyVerified'))

    $predecessorDisposition = Get-SqsProperty $QualificationRecord 'predecessorDisposition'
    if (@('ALL_ACCEPTED','NOT_ACCEPTED','UNKNOWN') -cnotcontains $predecessorDisposition) { throw 'predecessorDisposition is invalid.' }

    $scopeReady = ($frozen -and $requirementSetComplete -and ($inScopeMandatoryCount -eq $expectedMandatoryCount))
    $allCriteriaNotApplicable = ($criteria.Count -gt 0 -and $notApplicableIds.Count -eq $criteria.Count)
    if ($scopeReady -and $allCriteriaNotApplicable -and $exclusionProven -and $inScopeMandatoryFail.Count -eq 0 -and $inScopeMandatoryUnknown.Count -eq 0) {
        $digestInput = ConvertTo-SharnouCanonicalJson $QualificationRecord
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try { $inputDigest = ([BitConverter]::ToString($sha.ComputeHash([System.Text.UTF8Encoding]::new($false).GetBytes($digestInput)))).Replace('-','').ToLowerInvariant() }
        finally { $sha.Dispose() }
        return [pscustomobject][ordered]@{
            schemaVersion = 'sharnou.devagent.qualification-disposition/1'
            policyVersion = 'SQS-1.1'
            qualificationId = [string]$qualificationId
            target = [pscustomobject][ordered]@{ repository=$repository; branch=$branch; commitSha=$targetCommitSha; treeSha=$targetTreeSha }
            riskTier = $riskTier
            disposition = 'EXCLUDE'
            reasonCodes = @('WHOLE_UNIT_SCOPE_EXCLUSION_PROVEN')
            passedRequirementIds = @()
            failedRequirementIds = @()
            unknownRequirementIds = @()
            notApplicableRequirementIds = @($notApplicableIds.ToArray())
            advisoryFindingIds = @()
            nextActions = @('PRESERVE_AUDIT_HISTORY','LINK_CANONICAL_OWNER_OR_SCOPE_RATIONALE')
            inputRecordSha256 = $inputDigest
            executionAuthorization = 'DISABLED'
            sideEffects = 'NONE'
        }
    }

    $reviserReasons = New-Object System.Collections.ArrayList
    $deferReasons = New-Object System.Collections.ArrayList
    if ($inScopeMandatoryFail.Count -gt 0) { $null = $reviserReasons.Add('PROVEN_MANDATORY_REQUIREMENT_FAILURE') }
    if ($criticalDiscrepancies -gt 0 -and $packageTrusted) { $null = $reviserReasons.Add('UNEXPLAINED_CRITICAL_EVIDENCE_DISCREPANCY') }

    if ($metaVerdict -ceq 'FAIL' -and $metaTrusted) {
        if ($metaOwner -ceq 'QUALIFICATION_UNIT') { $null = $reviserReasons.Add('QUALIFICATION_VERIFIER_FAILED_ITS_OWN_META_TESTS') }
        else { $null = $deferReasons.Add('EXTERNAL_VERIFIER_NOT_QUALIFIED') }
    } elseif ($metaVerdict -ceq 'PASS') {
        if (-not $metaTrusted -or -not $metaComplete) {
            if ($metaOwner -ceq 'QUALIFICATION_UNIT' -and $metaTrusted) { $null = $reviserReasons.Add('QUALIFICATION_VERIFIER_META_TEST_INVARIANT_FAILED') }
            else { $null = $deferReasons.Add('VERIFIER_META_EVIDENCE_INCOMPLETE_OR_STALE') }
        }
    } else {
        $null = $deferReasons.Add('VERIFIER_META_TESTS_UNKNOWN')
    }

    if ($packageStatus -ceq 'FAILED' -and $packageTrusted) {
        $null = $reviserReasons.Add('EVIDENCE_PACKAGE_INTEGRITY_FAILURE')
    } elseif ($packageStatus -cne 'VERIFIED' -or -not $packageTrusted) {
        $null = $deferReasons.Add('EVIDENCE_PACKAGE_NOT_INDEPENDENTLY_VERIFIED')
    }
    if ($reviewStatus -ceq 'REVISE' -and $reviewTrusted) {
        $null = $reviserReasons.Add('INDEPENDENT_REVIEW_FOUND_IN_SCOPE_DEFECT')
    } elseif ($reviewStatus -cne 'ACCEPTED' -or -not $reviewTrusted) {
        $null = $deferReasons.Add('INDEPENDENT_REVIEW_MISSING_STALE_OR_UNVERIFIED')
    }
    if ($predecessorDisposition -cne 'ALL_ACCEPTED') { $null = $deferReasons.Add('PREDECESSOR_GATES_NOT_ACCEPTED') }
    if (-not $scopeReady) { $null = $deferReasons.Add('SCOPE_OR_REQUIREMENT_MAPPING_INCOMPLETE') }
    if ($inScopeMandatoryCount -eq 0) { $null = $deferReasons.Add('NO_APPLICABLE_MANDATORY_REQUIREMENTS') }
    if ($inScopeMandatoryUnknown.Count -gt 0) { $null = $deferReasons.Add('MANDATORY_REQUIREMENT_EVIDENCE_UNKNOWN') }

    $disposition = 'DEFER'
    $nextActions = @('PRESERVE_ADVANCED_STATUS','RECORD_REACTIVATION_TRIGGER','RETRY_ON_QUALIFYING_EVIDENCE_CHANGE')
    $reasons = New-Object System.Collections.ArrayList
    foreach ($reason in $reviserReasons) { $null = $reasons.Add([string]$reason) }
    foreach ($reason in $deferReasons) { $null = $reasons.Add([string]$reason) }

    if ($reviserReasons.Count -gt 0) {
        $disposition = 'REVISE'
        $nextActions = @('PRESERVE_FAILURE_EVIDENCE','REPAIR_EXISTING_CANDIDATE','ADD_FAILING_REGRESSION','RERUN_IMPACTED_QUALIFICATION')
    } elseif ($deferReasons.Count -eq 0) {
        if ($inScopeMandatoryPass.Count -eq $inScopeMandatoryCount) {
            $disposition = 'ACCEPT'
            $nextActions = @('WRITE_TECHNICAL_ACCEPTANCE_RECORD','UPDATE_ACCEPTANCE_REGISTER','REMOVE_QUALIFIED_CANDIDATE_FROM_ADVANCED','KEEP_MERGE_RELEASE_DEPLOY_DISABLED')
            $null = $reasons.Add('ALL_MANDATORY_REQUIREMENTS_AND_META_GATES_PASSED')
        } else {
            $disposition = 'DEFER'
            $null = $reasons.Add('MANDATORY_PASS_SET_INCOMPLETE')
        }
    }

    $digestInput = ConvertTo-SharnouCanonicalJson $QualificationRecord
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $inputDigest = ([BitConverter]::ToString($sha.ComputeHash([System.Text.UTF8Encoding]::new($false).GetBytes($digestInput)))).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }

    return [pscustomobject][ordered]@{
        schemaVersion = 'sharnou.devagent.qualification-disposition/1'
        policyVersion = 'SQS-1.1'
        qualificationId = [string]$qualificationId
        target = [pscustomobject][ordered]@{ repository=$repository; branch=$branch; commitSha=$targetCommitSha; treeSha=$targetTreeSha }
        riskTier = $riskTier
        disposition = $disposition
        reasonCodes = @($reasons.ToArray() | Sort-Object -Unique)
        passedRequirementIds = @($inScopeMandatoryPass.ToArray() | Sort-Object -Unique)
        failedRequirementIds = @($inScopeMandatoryFail.ToArray() | Sort-Object -Unique)
        unknownRequirementIds = @($inScopeMandatoryUnknown.ToArray() | Sort-Object -Unique)
        notApplicableRequirementIds = @($notApplicableIds.ToArray() | Sort-Object -Unique)
        advisoryFindingIds = @($advisoryFindings.ToArray() | Sort-Object -Unique)
        nextActions = $nextActions
        inputRecordSha256 = $inputDigest
        executionAuthorization = 'DISABLED'
        sideEffects = 'NONE'
    }
}

Export-ModuleMember -Function Resolve-SharnouQualificationDisposition,ConvertTo-SharnouCanonicalJson,Read-SharnouQualificationJson
