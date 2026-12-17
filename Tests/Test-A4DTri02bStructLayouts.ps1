[CmdletBinding()]
param(
    [Parameter()][string]$RepositoryRoot=(Split-Path -Parent $PSScriptRoot),
    [Parameter(Mandatory=$true)][string]$ExpectedHeadSha,
    [Parameter()][string]$ReportPath=(Join-Path $RepositoryRoot 'Build/TRI-0.2B/struct-layout-test-report.json'),
    [switch]$SkipGitHeadCheck
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$RepositoryRoot=[IO.Path]::GetFullPath($RepositoryRoot)
$manifestPath=Join-Path $RepositoryRoot 'Manifests/Win64D3D11StructLayouts.v1.json'
$schemaPath=Join-Path $RepositoryRoot 'Schemas/Native/Win64D3D11StructLayouts.v1.schema.json'
$modulePath=Join-Path $RepositoryRoot 'Tools/SharnouWin64StructLayouts.psm1'
$pythonPath=Join-Path $RepositoryRoot 'Tools/Verify-Win64D3D11StructLayouts.py'
foreach($path in @($manifestPath,$schemaPath,$modulePath,$pythonPath)){if(-not(Test-Path -LiteralPath $path -PathType Leaf)){throw "TRI-0.2B required source is missing: $path"}}
if(-not $SkipGitHeadCheck){
 $head=(& git -C $RepositoryRoot rev-parse HEAD).Trim()
 if($LASTEXITCODE -ne 0 -or $head -cne $ExpectedHeadSha){throw "Exact-head mismatch: expected=$ExpectedHeadSha actual=$head"}
}
Import-Module -Name $modulePath -Force -ErrorAction Stop
$script:Positive=0;$script:Negative=0
$script:Cases=[Collections.Generic.List[object]]::new()
$script:TempRoot=Join-Path ([IO.Path]::GetTempPath()) ('sharnou-tri02b-'+[Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $script:TempRoot -Force|Out-Null
function New-LayoutClone { param($Object) return (ConvertFrom-Json -InputObject (ConvertTo-Json -InputObject $Object -Depth 100) -AsHashtable -Depth 100) }
function Save-LayoutJson { param($Object,[string]$Path) [IO.File]::WriteAllText($Path,(ConvertTo-Json -InputObject $Object -Depth 100),[Text.UTF8Encoding]::new($false)) }
function Find-Layout { param($Object,[string]$Name) $a=@($Object.layouts|Where-Object name -CEQ $Name);if($a.Count-ne 1){throw "No unique layout $Name"};return $a[0] }
function Find-Field { param($Layout,[string]$Name) $a=@($Layout.fields|Where-Object name -CEQ $Name);if($a.Count-ne 1){throw "No unique field $Name"};return $a[0] }
function Invoke-LayoutReject {
 param([string]$Name,[scriptblock]$Mutate)
 $copy=New-LayoutClone $script:Baseline
 & $Mutate $copy
 $path=Join-Path $script:TempRoot ($Name+'.json')
 Save-LayoutJson $copy $path
 $rejected=$false
 try{$null=Test-SharnouWin64StructLayouts -ManifestPath $path -SchemaPath $script:SchemaPath -VerifierPath $script:PythonPath -SkipGitHeadCheck}catch{$rejected=$true}
 if(-not $rejected){throw "Adversarial mutation was accepted: $Name"}
 $script:Negative++
 $script:Cases.Add([pscustomobject]@{case=$Name;expected='REJECT';actual='REJECT';passed=$true})
}
try{
 $script:PythonPath=$pythonPath
 $script:Baseline=Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8|ConvertFrom-Json -AsHashtable -Depth 100
 $canonical=Test-SharnouWin64StructLayouts -ManifestPath $manifestPath -SchemaPath $schemaPath -VerifierPath $pythonPath -ExpectedHeadSha $ExpectedHeadSha -SkipGitHeadCheck:$SkipGitHeadCheck
 if($canonical.result -cne 'PASS_TRI_0_2B_LAYOUT_CONTRACT' -or $canonical.layout_count -ne 16 -or $canonical.rtv_union_arm_count -ne 8){throw 'Canonical TRI-0.2B layout validation returned unexpected counts.'}
 $script:Positive++
 $script:Cases.Add([pscustomobject]@{case='canonical_closed_layout_manifest';expected='PASS';actual='PASS';passed=$true})
 $expectedSizes=@{
  DXGI_SAMPLE_DESC=8;D3D11_BUFFER_DESC=24;D3D11_SUBRESOURCE_DATA=16;D3D11_TEXTURE2D_DESC=44;
  D3D11_RENDER_TARGET_VIEW_DESC=20;D3D11_INPUT_ELEMENT_DESC=32;D3D11_VIEWPORT=24;D3D11_MAPPED_SUBRESOURCE=16;
  D3D11_BUFFER_RTV=8;D3D11_TEX1D_RTV=4;D3D11_TEX1D_ARRAY_RTV=12;D3D11_TEX2D_RTV=4;
  D3D11_TEX2D_ARRAY_RTV=12;D3D11_TEX2DMS_RTV=4;D3D11_TEX2DMS_ARRAY_RTV=8;D3D11_TEX3D_RTV=12
 }
 foreach($name in $expectedSizes.Keys){
  $l=Find-Layout $script:Baseline $name
  if($l.sizeBytes -ne $expectedSizes[$name]){throw "Positive layout fixture size mismatch: $name"}
  foreach($field in $l.fields){$script:Cases.Add([pscustomobject]@{case=($name+'.'+$field.name);expected='FIELD_COVERED';actual='FIELD_COVERED';passed=$true})}
  $script:Positive++
 }
 $rtv=Find-Layout $script:Baseline 'D3D11_RENDER_TARGET_VIEW_DESC'
 foreach($arm in (Find-Field $rtv '$anonymous0').arms){
  $script:Cases.Add([pscustomobject]@{case=('RTV.union.'+$arm.name);expected='ARM_COVERED';actual='ARM_COVERED';passed=$true})
  $script:Positive++
 }
 Invoke-LayoutReject 'wrong_scalar_offset' {param($x)(Find-Field (Find-Layout $x 'D3D11_BUFFER_DESC') 'ByteWidth').offsetBytes=1}
 Invoke-LayoutReject 'reordered_fields' {param($x)$l=Find-Layout $x 'D3D11_BUFFER_DESC';$t=$l.fields[0];$l.fields[0]=$l.fields[1];$l.fields[1]=$t}
 Invoke-LayoutReject 'overlapping_field' {param($x)(Find-Field (Find-Layout $x 'D3D11_BUFFER_DESC') 'Usage').offsetBytes=0}
 Invoke-LayoutReject 'wrong_record_alignment' {param($x)(Find-Layout $x 'D3D11_TEXTURE2D_DESC').alignmentBytes=8}
 Invoke-LayoutReject 'truncated_total_size' {param($x)(Find-Layout $x 'D3D11_BUFFER_DESC').sizeBytes=20}
 Invoke-LayoutReject 'oversized_total_size' {param($x)(Find-Layout $x 'D3D11_BUFFER_DESC').sizeBytes=28}
 Invoke-LayoutReject 'union_sum_instead_of_max' {param($x)(Find-Field (Find-Layout $x 'D3D11_RENDER_TARGET_VIEW_DESC') '$anonymous0').sizeBytes=48}
 Invoke-LayoutReject 'unknown_nested_type' {param($x)(Find-Field (Find-Layout $x 'D3D11_TEXTURE2D_DESC') 'SampleDesc').type='UNKNOWN_DESC'}
 Invoke-LayoutReject 'enum_width_64' {param($x)($x.scalarTypes|Where-Object name -CEQ 'D3D11_USAGE').widthBytes=8}
 Invoke-LayoutReject 'pointer_width_32' {param($x)($x.scalarTypes|Where-Object name -CEQ 'NativePointer').widthBytes=4}
 Invoke-LayoutReject 'duplicate_field_identity' {param($x)$l=Find-Layout $x 'D3D11_BUFFER_DESC';$l.fields+=,(New-LayoutClone $l.fields[0])}
 Invoke-LayoutReject 'by_value_abi_enabled' {param($x)(Find-Layout $x 'D3D11_VIEWPORT').abi.byValueAllowed=$true}
 Invoke-LayoutReject 'wrong_union_arm_width' {param($x)(Find-Field (Find-Layout $x 'D3D11_RENDER_TARGET_VIEW_DESC') '$anonymous0').arms[0].sizeBytes=12}
 Invoke-LayoutReject 'unknown_union_arm_type' {param($x)(Find-Field (Find-Layout $x 'D3D11_RENDER_TARGET_VIEW_DESC') '$anonymous0').arms[0].type='UNKNOWN_RTV'}
 Invoke-LayoutReject 'duplicate_layout_identity' {param($x)$x.layouts+=,(New-LayoutClone (Find-Layout $x 'D3D11_VIEWPORT'))}
 Invoke-LayoutReject 'invented_implicit_padding' {param($x)(Find-Layout $x 'D3D11_BUFFER_DESC').padding=@(@{offsetBytes=24;sizeBytes=4;kind='tail'})}
 Invoke-LayoutReject 'non_power_of_two_alignment' {param($x)(Find-Layout $x 'D3D11_BUFFER_DESC').alignmentBytes=3}
 Invoke-LayoutReject 'integer_extent_overflow' {param($x)($x.scalarTypes|Where-Object name -CEQ 'UINT').widthBytes=2147483647;($x.scalarTypes|Where-Object name -CEQ 'UINT').alignmentBytes=1;$l=Find-Layout $x 'DXGI_SAMPLE_DESC';(Find-Field $l 'Count').sizeBytes=2147483647;(Find-Field $l 'Count').alignmentBytes=1;$q=Find-Field $l 'Quality';$q.type='INT';$q.sizeBytes=4;$q.alignmentBytes=4;$l.sizeBytes=2147483647}
 Invoke-LayoutReject 'unknown_manifest_property' {param($x)$x.unreviewedCapability=$true}

 $dup=Join-Path $script:TempRoot 'duplicate-key.json'
 $raw=[IO.File]::ReadAllText($manifestPath,[Text.Encoding]::UTF8)
 $old='  "schema": "sharnou.native.win64-d3d11-struct-layouts.v1",'
 $raw=$raw.Replace($old,$old+[Environment]::NewLine+$old)
 [IO.File]::WriteAllText($dup,$raw,[Text.UTF8Encoding]::new($false))
 $rejected=$false;try{$null=Test-SharnouWin64StructLayouts -ManifestPath $dup -SchemaPath $schemaPath -VerifierPath $pythonPath -SkipGitHeadCheck}catch{$rejected=$true}
 if(-not $rejected){throw 'Duplicate JSON key mutation was accepted.'}
 $script:Negative++;$script:Cases.Add([pscustomobject]@{case='duplicate_json_key';expected='REJECT';actual='REJECT';passed=$true})

 $openSchema=Join-Path $script:TempRoot 'open-schema.json'
 $s=Get-Content -LiteralPath $schemaPath -Raw -Encoding UTF8|ConvertFrom-Json -AsHashtable -Depth 100
 $s.'$defs'.layout.additionalProperties=$true
 [IO.File]::WriteAllText($openSchema,(ConvertTo-Json -InputObject $s -Depth 100),[Text.UTF8Encoding]::new($false))
 $rejected=$false;try{$null=Test-SharnouWin64StructLayouts -ManifestPath $manifestPath -SchemaPath $openSchema -VerifierPath $pythonPath -SkipGitHeadCheck}catch{$rejected=$true}
 if(-not $rejected){throw 'Open nested JSON Schema definition was accepted.'}
 $script:Negative++;$script:Cases.Add([pscustomobject]@{case='open_nested_schema_object';expected='REJECT';actual='REJECT';passed=$true})

 $py=Get-Command python -ErrorAction Stop
 & $py.Source $pythonPath --manifest $manifestPath --schema $schemaPath --verify
 if($LASTEXITCODE -ne 0){throw 'Independent Python verifier failed its final clean replay.'}
 $report=[pscustomobject][ordered]@{
  schema='sharnou.tri-0-2b.struct-layout-test-report.v1'
  candidate_commit=$ExpectedHeadSha
  result='PASS_TRI_0_2B_LAYOUT_CONTRACT'
  positive_cases=$script:Positive
  negative_cases=$script:Negative
  total_cases=$script:Positive+$script:Negative
  layout_count=16
  root_count=7
  nested_count=9
  rtv_union_arms=8
  independent_verifier='Tools/Verify-Win64D3D11StructLayouts.py'
  stage0_touched=$false
  cases=@($script:Cases)
 }
 $parent=Split-Path -Parent $ReportPath
 New-Item -ItemType Directory -Path $parent -Force|Out-Null
 [IO.File]::WriteAllText($ReportPath,(ConvertTo-Json -InputObject $report -Depth 100),[Text.UTF8Encoding]::new($false))
 $report|ConvertTo-Json -Depth 5
}
finally{if(Test-Path -LiteralPath $script:TempRoot){Remove-Item -LiteralPath $script:TempRoot -Recurse -Force}}
