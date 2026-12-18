Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Assert-SharnouStructLayoutKeys {
    param([Parameter(Mandatory=$true)][object]$Object,[Parameter(Mandatory=$true)][string[]]$Expected,[Parameter(Mandatory=$true)][string]$Context)
    if ($null -eq $Object -or $Object -is [string] -or $Object -is [ValueType] -or $Object -is [System.Array]) { throw "$Context must be one JSON object." }
    $actual = @($Object.Keys | ForEach-Object { [string]$_ } | Sort-Object -CaseSensitive)
    $wanted = @($Expected | Sort-Object -CaseSensitive)
    if (($actual -join '|') -cne ($wanted -join '|')) { throw "$Context has missing or unknown properties." }
}
function ConvertTo-SharnouStructLayoutInt64 {
    param([object]$Value,[string]$Context,[long]$Minimum=0)
    if ($Value -isnot [byte] -and $Value -isnot [sbyte] -and $Value -isnot [int16] -and $Value -isnot [uint16] -and $Value -isnot [int32] -and $Value -isnot [uint32] -and $Value -isnot [int64] -and $Value -isnot [uint64]) { throw "$Context must be an integer." }
    try { $n=[Convert]::ToInt64($Value,[Globalization.CultureInfo]::InvariantCulture) } catch { throw "$Context is outside signed 64-bit arithmetic." }
    if ($n -lt $Minimum -or $n -gt 2147483647) { throw "$Context is outside the closed supported range." }
    return $n
}
function Add-SharnouStructLayoutChecked {
    param([long]$Left,[long]$Right,[string]$Context)
    if ($Left -lt 0 -or $Right -lt 0 -or $Left -gt (2147483647-$Right)) { throw "$Context exceeds the supported 31-bit layout arithmetic range or overflows." }
    return [long]($Left+$Right)
}
function Align-SharnouStructLayoutChecked {
    param([long]$Value,[long]$Alignment,[string]$Context)
    if ($Value -lt 0 -or $Value -gt 2147483647 -or $Alignment -lt 1 -or $Alignment -gt 16 -or (($Alignment -band ($Alignment-1)) -ne 0)) { throw "$Context has an invalid or overflowing alignment request." }
    $rem=$Value % $Alignment
    if ($rem -eq 0) { return $Value }
    return (Add-SharnouStructLayoutChecked -Left $Value -Right ($Alignment-$rem) -Context $Context)
}
function Test-SharnouWin64StructLayouts {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string]$ManifestPath,
        [Parameter(Mandatory=$true)][string]$SchemaPath,
        [string]$ExpectedHeadSha='',
        [string]$VerifierPath=(Join-Path $PSScriptRoot 'Verify-Win64D3D11StructLayouts.py'),
        [switch]$SkipGitHeadCheck,
        [switch]$SkipIndependentPython
    )
    $requiredPaths=@($ManifestPath,$SchemaPath)
    if (-not $SkipIndependentPython) { $requiredPaths += $VerifierPath }
    foreach ($path in $requiredPaths) { if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "TRI-0.2B required source is missing: $path" } }
    if (-not $SkipGitHeadCheck -and $ExpectedHeadSha) {
        $head=(& git -C (Split-Path -Parent $PSScriptRoot) rev-parse HEAD).Trim()
        if ($LASTEXITCODE -ne 0 -or $head -cne $ExpectedHeadSha) { throw "Exact-head mismatch: expected=$ExpectedHeadSha actual=$head" }
    }
    if (-not $SkipIndependentPython) {
        $python=Get-Command python -ErrorAction Stop
        # Capture stdout so the verifier's JSON report does not leak into this function's
        # success pipeline and turn the returned contract object into an array.
        $pythonReport = & $python.Source $VerifierPath --manifest $ManifestPath --schema $SchemaPath --verify
        if ($LASTEXITCODE -ne 0) { throw "Independent Python structure-layout verification failed with exit code $LASTEXITCODE." }
        if (@($pythonReport).Count -ne 1) { throw 'Independent Python verifier did not emit exactly one report line.' }
    }

    $manifest=Get-Content -LiteralPath $ManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json -AsHashtable -Depth 100
    Assert-SharnouStructLayoutKeys $manifest @('schema','contractVersion','target','sourceBaseline','scalarTypes','rootTypes','nestedTypes','layouts','paddingPolicy','qualificationBoundary','exclusions') 'Manifest'
    if ($manifest.schema -cne 'sharnou.native.win64-d3d11-struct-layouts.v1' -or $manifest.contractVersion -ne 1) { throw 'Unsupported TRI-0.2B manifest identity.' }
    Assert-SharnouStructLayoutKeys $manifest.target @('architecture','format','pointerSizeBytes','endianness') 'Target'
    if ($manifest.target.architecture -cne 'AMD64' -or $manifest.target.format -cne 'PE32+' -or $manifest.target.pointerSizeBytes -ne 8 -or $manifest.target.endianness -cne 'little') { throw 'Target is not the closed Win64 AMD64 PE32+ ABI.' }
    Assert-SharnouStructLayoutKeys $manifest.paddingPolicy @('mode','implicitPaddingAllowed','emptyPaddingMeansNoInteriorOrTailPadding') 'Padding policy'
    if ($manifest.paddingPolicy.mode -cne 'explicit_only' -or $manifest.paddingPolicy.implicitPaddingAllowed -ne $false) { throw 'Implicit padding is prohibited.' }

    $typeMap=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($t in $manifest.scalarTypes) {
        Assert-SharnouStructLayoutKeys $t @('name','kind','representation','widthBytes','alignmentBytes','signed','aliasOf') "Scalar type"
        if ($typeMap.ContainsKey([string]$t.name)) { throw "Duplicate scalar type '$($t.name)'." }
        $w=ConvertTo-SharnouStructLayoutInt64 $t.widthBytes "Type $($t.name) width" 1
        $a=ConvertTo-SharnouStructLayoutInt64 $t.alignmentBytes "Type $($t.name) alignment" 1
        if ($a -gt 8 -or (($a -band ($a-1)) -ne 0) -or (($w % $a) -ne 0)) { throw "Type '$($t.name)' has invalid width/alignment." }
        $typeMap.Add([string]$t.name,$t)
    }
    foreach ($t in $manifest.scalarTypes) {
        if ($t.kind -ceq 'alias') {
            if (-not $typeMap.ContainsKey([string]$t.aliasOf)) { throw "Type '$($t.name)' aliases an unknown identity." }
            $target=$typeMap[[string]$t.aliasOf]
            if ($t.widthBytes -ne $target.widthBytes -or $t.alignmentBytes -ne $target.alignmentBytes) { throw "Alias '$($t.name)' does not preserve target representation." }
        } elseif ($t.aliasOf -and $t.kind -cne 'enum') { throw "Unexpected alias target on '$($t.name)'." }
    }
    foreach ($required in @('UINT','INT','FLOAT','D3D11_USAGE','DXGI_FORMAT','D3D11_RTV_DIMENSION','D3D11_INPUT_CLASSIFICATION','NativePointer','LPCSTR')) {
        if (-not $typeMap.ContainsKey($required)) { throw "Required scalar identity '$required' is absent." }
    }
    foreach ($enum in @('D3D11_USAGE','DXGI_FORMAT','D3D11_RTV_DIMENSION','D3D11_INPUT_CLASSIFICATION')) {
        $t=$typeMap[$enum]; if ($t.kind -cne 'enum' -or $t.widthBytes -ne 4 -or $t.alignmentBytes -ne 4 -or $t.signed -ne $true) { throw "Enum '$enum' must be signed 32-bit." }
    }
    if ($typeMap['NativePointer'].widthBytes -ne 8 -or $typeMap['NativePointer'].alignmentBytes -ne 8 -or $typeMap['LPCSTR'].widthBytes -ne 8) { throw 'Win64 pointer identities must be eight bytes.' }

    $layouts=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($l in $manifest.layouts) {
        Assert-SharnouStructLayoutKeys $l @('name','kind','sizeBytes','alignmentBytes','fields','padding','abi') "Layout"
        if ($layouts.ContainsKey([string]$l.name)) { throw "Duplicate layout identity '$($l.name)'." }
        $layouts.Add([string]$l.name,$l)
    }
    $computed=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($layoutEntry in $manifest.layouts) {
        $name=[string]$layoutEntry.name
        $l=$layoutEntry
        if ($l.kind -cne 'struct') { throw "Unsupported record kind in '$name'." }
        Assert-SharnouStructLayoutKeys $l.abi @('externalCallPassing','byValueAllowed') "Layout $name ABI policy"
        if ($l.abi.externalCallPassing -cne 'pointer_only' -or $l.abi.byValueAllowed -ne $false) { throw "Layout '$name' permits forbidden by-value ABI passing." }
        $recordAlign=ConvertTo-SharnouStructLayoutInt64 $l.alignmentBytes "$name alignment" 1
        if ($recordAlign -gt 8 -or (($recordAlign -band ($recordAlign-1)) -ne 0)) { throw "Layout '$name' alignment is invalid." }
        $cursor=[long]0; $maxAlign=[long]1
        $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($field in $l.fields) {
            if ($null -eq $field.name -or -not $seen.Add([string]$field.name)) { throw "Layout '$name' contains duplicate/empty field identities." }
            $kind=[string]$field.kind
            if ($kind -ceq 'union') {
                Assert-SharnouStructLayoutKeys $field @('name','kind','offsetBytes','sizeBytes','alignmentBytes','arms') "$name union"
                $armNames=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
                $armMax=[long]0; $armAlign=[long]1
                foreach ($arm in $field.arms) {
                    Assert-SharnouStructLayoutKeys $arm @('name','type','sizeBytes','alignmentBytes') "$name union arm"
                    if (-not $armNames.Add([string]$arm.name)) { throw "$name union has duplicate arm names." }
                    $at=[string]$arm.type
                    if ($typeMap.ContainsKey($at)) { $aw=[long]$typeMap[$at].widthBytes; $aa=[long]$typeMap[$at].alignmentBytes }
                    elseif ($computed.ContainsKey($at)) { $aw=[long]$computed[$at].sizeBytes; $aa=[long]$computed[$at].alignmentBytes }
                    else { throw "$name union arm '$($arm.name)' references unknown or forward layout '$at'." }
                    if ($arm.sizeBytes -ne $aw -or $arm.alignmentBytes -ne $aa) { throw "$name union arm '$($arm.name)' width/alignment mismatch." }
                    if ($aw -gt $armMax) { $armMax=$aw }; if ($aa -gt $armAlign) { $armAlign=$aa }
                }
                $fw=$armMax; $fa=$armAlign
                if ($field.sizeBytes -ne $fw -or $field.alignmentBytes -ne $fa) { throw "$name union size must be max(arm sizes), and alignment max(arm alignments)." }
            } elseif ($kind -ceq 'scalar' -or $kind -ceq 'nested') {
                Assert-SharnouStructLayoutKeys $field @('name','kind','type','offsetBytes','sizeBytes','alignmentBytes') "$name field"
                $ft=[string]$field.type
                if ($kind -ceq 'scalar') {
                    if (-not $typeMap.ContainsKey($ft)) { throw "$name field '$($field.name)' references unknown scalar '$ft'." }
                    $fw=[long]$typeMap[$ft].widthBytes; $fa=[long]$typeMap[$ft].alignmentBytes
                } else {
                    if (-not $computed.ContainsKey($ft)) { throw "$name field '$($field.name)' references unknown or forward nested layout '$ft'." }
                    $fw=[long]$computed[$ft].sizeBytes; $fa=[long]$computed[$ft].alignmentBytes
                }
                if ($field.sizeBytes -ne $fw -or $field.alignmentBytes -ne $fa) { throw "$name field '$($field.name)' width/alignment mismatch." }
            } else { throw "$name contains unsupported field kind '$kind'." }
            $expectedOffset=Align-SharnouStructLayoutChecked -Value $cursor -Alignment $fa -Context "$name field $($field.name)"
            $actualOffset=ConvertTo-SharnouStructLayoutInt64 $field.offsetBytes "$name field offset"
            if ($actualOffset -ne $expectedOffset) { throw "$name field '$($field.name)' offset mismatch: expected $expectedOffset actual $actualOffset." }
            if ($expectedOffset -gt $cursor) { throw "$name contains unrecorded interior padding." }
            $cursor=Add-SharnouStructLayoutChecked -Left $expectedOffset -Right $fw -Context "$name field extent"
            if ($fa -gt $maxAlign) { $maxAlign=$fa }
        }
        if ($recordAlign -ne $maxAlign) { throw "Layout '$name' record alignment does not equal maximum field alignment." }
        $computedSize=Align-SharnouStructLayoutChecked -Value $cursor -Alignment $recordAlign -Context "$name tail"
        if ($computedSize -ne $cursor) { throw "Layout '$name' contains unrecorded tail padding." }
        if (@($l.padding).Count -ne 0) { throw "Layout '$name' declares padding although this closed Win64 set has none." }
        if ($l.sizeBytes -ne $computedSize) { throw "Layout '$name' size mismatch: expected $computedSize actual $($l.sizeBytes)." }
        $computed.Add($name,[pscustomobject]@{sizeBytes=$computedSize;alignmentBytes=$recordAlign})
    }
    $expectedRoots=@('D3D11_BUFFER_DESC','D3D11_SUBRESOURCE_DATA','D3D11_TEXTURE2D_DESC','D3D11_RENDER_TARGET_VIEW_DESC','D3D11_INPUT_ELEMENT_DESC','D3D11_VIEWPORT','D3D11_MAPPED_SUBRESOURCE')
    $expectedNested=@('DXGI_SAMPLE_DESC','D3D11_BUFFER_RTV','D3D11_TEX1D_RTV','D3D11_TEX1D_ARRAY_RTV','D3D11_TEX2D_RTV','D3D11_TEX2D_ARRAY_RTV','D3D11_TEX2DMS_RTV','D3D11_TEX2DMS_ARRAY_RTV','D3D11_TEX3D_RTV')
    if ((@($manifest.rootTypes | Sort-Object) -join '|') -cne (@($expectedRoots | Sort-Object) -join '|')) { throw 'Root structure universe differs from the closed seven-type set.' }
    if ((@($manifest.nestedTypes | Sort-Object) -join '|') -cne (@($expectedNested | Sort-Object) -join '|')) { throw 'Nested structure universe differs from the closed nine-type set.' }
    if ($computed.Count -ne 16 -or (@($expectedRoots+$expectedNested | Where-Object { -not $computed.ContainsKey($_) }).Count -ne 0)) { throw 'Closed structure universe must contain exactly sixteen records.' }
    $rtv=@($layouts['D3D11_RENDER_TARGET_VIEW_DESC'].fields | Where-Object { $_.kind -ceq 'union' })
    if (@($rtv).Count -ne 1 -or @($rtv[0].arms).Count -ne 8 -or $rtv[0].sizeBytes -ne 12 -or $rtv[0].offsetBytes -ne 8) { throw 'RTV descriptor must contain its eight-arm, 12-byte union at offset 8.' }
    return [pscustomobject][ordered]@{
        result='PASS_TRI_0_2B_LAYOUT_CONTRACT'
        layout_count=$computed.Count
        root_count=$expectedRoots.Count
        nested_count=$expectedNested.Count
        scalar_type_count=$typeMap.Count
        rtv_union_arm_count=@($rtv[0].arms).Count
        arithmetic='independent_power_of_two_align_up_and_max_union'
        padding='zero_unrecorded_interior_or_tail_padding'
    }
}

function Read-SharnouWin64StructLayoutRegistry {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string]$ManifestPath,
        [Parameter(Mandatory=$true)][string]$SchemaPath,
        [string]$VerifierPath=(Join-Path $PSScriptRoot 'Verify-Win64D3D11StructLayouts.py')
    )
    # Stage0 consumes only the PowerShell-validated closed registry. The independent
    # Python implementation remains a separate CI acceptance oracle, not a compiler
    # runtime prerequisite.
    $validation=Test-SharnouWin64StructLayouts -ManifestPath $ManifestPath -SchemaPath $SchemaPath -VerifierPath $VerifierPath -SkipGitHeadCheck -SkipIndependentPython
    if ($validation.result -cne 'PASS_TRI_0_2B_LAYOUT_CONTRACT' -or $validation.layout_count -ne 16) {
        throw 'Stage0 refused an unqualified TRI-0.2B structure-layout registry.'
    }
    $manifest=Get-Content -LiteralPath $ManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json -AsHashtable -Depth 100
    $scalarTypes=[System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
    foreach($scalar in $manifest.scalarTypes){
        $scalarName=[string]$scalar.name
        if($scalarTypes.ContainsKey($scalarName)){throw "Duplicate Stage0 scalar layout identity '$scalarName'."}
        $scalarTypes.Add($scalarName,[pscustomobject][ordered]@{
            Name=$scalarName;Kind=[string]$scalar.kind;Representation=[string]$scalar.representation
            WidthBytes=[int]$scalar.widthBytes;AlignmentBytes=[int]$scalar.alignmentBytes
            Signed=$scalar.signed;AliasOf=$scalar.aliasOf
        })
    }
    if($scalarTypes.Count -ne 9){throw "Stage0 scalar layout registry must contain 9 scalar identities; found $($scalarTypes.Count)."}
    $layouts=[System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
    foreach ($layout in $manifest.layouts) {
        $name=[string]$layout.name
        if ($layouts.ContainsKey($name)) { throw "Duplicate Stage0 structure-layout identity '$name'." }
        $descriptor=[pscustomobject][ordered]@{
            Schema='sharnou.compiler.native-struct-layout-descriptor.v1'
            Name=$name
            Kind=[string]$layout.kind
            SizeBytes=[int]$layout.sizeBytes
            AlignmentBytes=[int]$layout.alignmentBytes
            PointerOnlyAbi=([string]$layout.abi.externalCallPassing -ceq 'pointer_only')
            ByValueAllowed=[bool]$layout.abi.byValueAllowed
            Fields=@($layout.fields)
            Layout=$layout
        }
        if (-not $descriptor.PointerOnlyAbi -or $descriptor.ByValueAllowed) {
            throw "Stage0 structure '$name' violates the pointer-only ABI boundary."
        }
        $layouts.Add($name,$descriptor)
    }
    if ($layouts.Count -ne 16) { throw "Stage0 closed structure registry must contain 16 layouts; found $($layouts.Count)." }
    return [pscustomobject][ordered]@{
        Schema='sharnou.compiler.native-struct-layout-registry.v1'
        ContractVersion=1
        ManifestPath=[IO.Path]::GetFullPath($ManifestPath)
        SchemaPath=[IO.Path]::GetFullPath($SchemaPath)
        ManifestSha256=(Get-FileHash -LiteralPath $ManifestPath -Algorithm SHA256).Hash.ToLowerInvariant()
        SchemaSha256=(Get-FileHash -LiteralPath $SchemaPath -Algorithm SHA256).Hash.ToLowerInvariant()
        LayoutCount=$layouts.Count
        ScalarTypeCount=$scalarTypes.Count
        ScalarTypes=$scalarTypes
        RootTypes=@($manifest.rootTypes)
        NestedTypes=@($manifest.nestedTypes)
        Layouts=$layouts
    }
}
function Resolve-SharnouWin64StructLayout {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object]$Registry,
        [Parameter(Mandatory=$true)][string]$Name
    )
    if ($null -eq $Registry -or $null -eq $Registry.Layouts -or -not $Registry.Layouts.ContainsKey($Name)) {
        throw "NativeStructRef target '$Name' is not in the closed sixteen-layout registry."
    }
    return $Registry.Layouts[$Name]
}
Export-ModuleMember -Function Test-SharnouWin64StructLayouts, Read-SharnouWin64StructLayoutRegistry, Resolve-SharnouWin64StructLayout
