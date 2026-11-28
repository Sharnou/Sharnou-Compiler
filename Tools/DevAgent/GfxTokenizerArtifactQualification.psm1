Set-StrictMode -Version 2.0
Import-Module (Join-Path $PSScriptRoot 'GfxBpeTokenizer.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'GfxTokenizerPipeline.psm1') -Force
$script:GfxPipelinePrivateModule = Get-Module GfxTokenizerPipeline

function Read-GfxQualifiedJson {
 param([string]$Path,[long]$MaxBytes)
 return (& $script:GfxPipelinePrivateModule { param($p,$m) Read-GfxPipelineJsonFile -Path $p -MaxBytes $m } $Path $MaxBytes)
}
function Get-GfxQualifiedObjectEntries {
 param($Object)
 return (& $script:GfxPipelinePrivateModule { param($o) Get-GfxPipelineObjectEntries -Object $o } $Object)
}
function Assert-GfxQualifiedKeys {
 param($Object,[string[]]$Expected,[string]$Name)
 & $script:GfxPipelinePrivateModule { param($o,$e,$n) Assert-GfxPipelineKeys -Object $o -Expected $e -Name $n } $Object $Expected $Name
}
function Assert-GfxQualifiedFlag {
 param($Value,[string]$Name,[bool]$Expected)
 & $script:GfxPipelinePrivateModule { param($v,$n,$e) Assert-GfxPipelineFlag -Value $v -Name $n -Expected $e } $Value $Name $Expected
}

function Get-GfxTokenizerArtifactPath {
 param([string]$Root,[string]$Name,[long]$MaxBytes)
 $path=[IO.Path]::GetFullPath((Join-Path $Root $Name))
 $prefix=$Root.TrimEnd([IO.Path]::DirectorySeparatorChar,[IO.Path]::AltDirectorySeparatorChar)+[IO.Path]::DirectorySeparatorChar
 if(-not $path.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)){throw 'Artifact path escapes the intake root.'}
 if(-not(Test-Path -LiteralPath $path -PathType Leaf)){throw "Required tokenizer artifact '$Name' is missing."}
 $item=Get-Item -LiteralPath $path -Force
 if(($item.Attributes -band [IO.FileAttributes]::ReparsePoint)-ne 0){throw "Reparse-point artifact '$Name' is rejected."}
 if($item.Length -lt 1 -or $item.Length -gt $MaxBytes){throw "Artifact '$Name' is outside its configured size bound."}
 return [pscustomobject]@{
  path=$Name
  byteCount=[long]$item.Length
  sha256=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
  qualificationState='LOCAL_HASH_COMPUTED_NOT_PINNED'
 }
}

function Assert-GfxTokenizerVocabularyAgreement {
 param($Tokenizer,[string]$VocabPath)
 $external=Read-GfxQualifiedJson -Path $VocabPath -MaxBytes 8388608
 $entries=@(Get-GfxQualifiedObjectEntries -Object $external.Document)
 if($entries.Count -ne $Tokenizer.VocabularyCount){throw 'vocab.json entry count disagrees with tokenizer.json.'}
 foreach($entry in $entries){
  if($entry.Value -isnot [int] -and $entry.Value -isnot [long]){throw 'vocab.json contains a non-integer token ID.'}
  if(-not $Tokenizer.Bpe.Vocabulary.ContainsKey([string]$entry.Name) -or $Tokenizer.Bpe.Vocabulary[[string]$entry.Name] -ne [int]$entry.Value){throw "vocab.json disagrees with tokenizer.json for token '$($entry.Name)'."}
 }
 return $entries.Count
}

function Assert-GfxTokenizerMergeAgreement {
 param($Tokenizer,[string]$MergesPath)
 $bytes=[IO.File]::ReadAllBytes($MergesPath)
 if($bytes.Length -gt 4194304){throw 'merges.txt exceeds the 4 MiB cap.'}
 if($bytes.Length -ge 3 -and $bytes[0]-eq 0xEF -and $bytes[1]-eq 0xBB -and $bytes[2]-eq 0xBF){throw 'merges.txt BOM is rejected.'}
 try{$content=(New-Object Text.UTF8Encoding($false,$true)).GetString($bytes)}catch{throw 'merges.txt is not valid UTF-8.'}
 $lines=$content.Split([char]10)
 if($lines.Count -lt 1){throw 'merges.txt is empty.'}
 $header=$lines[0].TrimEnd([char]13)
 if($header -cne '#version: 0.2'){throw 'merges.txt version header is not the expected GPT-2 BPE format.'}
 $mergeLines=New-Object 'System.Collections.Generic.List[string]'
 for($i=1;$i -lt $lines.Count;$i++){
  $line=$lines[$i].TrimEnd([char]13)
  if($i -eq ($lines.Count-1) -and $line.Length -eq 0){continue}
  if($line.Length -eq 0){throw 'merges.txt contains an unexpected blank merge line.'}
  $mergeLines.Add($line)
 }
 if($mergeLines.Count -ne $Tokenizer.MergeCount){throw 'merges.txt merge count disagrees with tokenizer.json.'}
 for($i=0;$i -lt $mergeLines.Count;$i++){
  if([string]$mergeLines[$i] -cne [string]$Tokenizer.BpeMergeList[$i]){throw "merges.txt differs from tokenizer.json at merge rank $i."}
 }
 return $mergeLines.Count
}

function Assert-GfxSpecialTokenMapAgreement {
 param($Tokenizer,$ConfigDocument,[string]$SpecialMapPath)
 $file=Read-GfxQualifiedJson -Path $SpecialMapPath -MaxBytes 65536
 $map=$file.Document
 Assert-GfxQualifiedKeys $map @('additional_special_tokens','bos_token','eos_token','pad_token','unk_token') 'special_tokens_map.json'
 $lookup=New-Object 'System.Collections.Generic.Dictionary[string,int]' ([StringComparer]::Ordinal)
 foreach($special in $Tokenizer.SpecialTokens){$lookup.Add([string]$special.content,[int]$special.id)}
 foreach($field in @('bos_token','eos_token','pad_token','unk_token')){
  $record=$map.$field
  Assert-GfxQualifiedKeys $record @('content','lstrip','normalized','rstrip','single_word') "special_tokens_map.$field"
  if($record.content -isnot [string] -or -not $lookup.ContainsKey([string]$record.content)){throw "special_tokens_map.$field is not present in tokenizer.json added tokens."}
  foreach($flag in @('lstrip','normalized','rstrip','single_word')){Assert-GfxQualifiedFlag $record.$flag "special_tokens_map.$field.$flag" $false}
  if([string]$ConfigDocument.$field -cne [string]$record.content){throw "special_tokens_map.$field disagrees with tokenizer_config.json."}
 }
 if($map.additional_special_tokens -isnot [Array]){throw 'additional_special_tokens must be a JSON array.'}
 $additional=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
 foreach($token in $map.additional_special_tokens){
  if($token -isnot [string] -or -not $lookup.ContainsKey($token)){throw 'An additional special token is missing from tokenizer.json.'}
  if(-not $additional.Add($token)){throw 'additional_special_tokens contains a duplicate.'}
 }
 return [pscustomobject]@{specialTokenCount=$lookup.Count;additionalSpecialTokenCount=$additional.Count}
}

function Measure-GfxTokenizerArtifactBundle {
 [CmdletBinding()]
 param(
  [Parameter(Mandatory=$true)][string]$ArtifactRoot,
  [Parameter(Mandatory=$true)][string]$OutputPath,
  [string]$ExpectedRevision='02e84e7cc564d9c3ca090f978a4da4698ccaac29',
  [switch]$ForceOutput
 )
 $root=[IO.Path]::GetFullPath($ArtifactRoot)
 if(-not(Test-Path -LiteralPath $root -PathType Container)){throw 'ArtifactRoot must be an existing directory.'}
 $rootItem=Get-Item -LiteralPath $root -Force
 if(($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint)-ne 0){throw 'ArtifactRoot cannot be a reparse point.'}
 if($ExpectedRevision -cne '02e84e7cc564d9c3ca090f978a4da4698ccaac29'){throw 'This qualification profile is pinned to one immutable model revision.'}
 $files=[ordered]@{
  'tokenizer.json'=8388608
  'tokenizer_config.json'=262144
  'vocab.json'=8388608
  'merges.txt'=4194304
  'special_tokens_map.json'=65536
 }
 $observations=[ordered]@{}
 foreach($name in $files.Keys){
  $entry=Get-GfxTokenizerArtifactPath -Root $root -Name $name -MaxBytes $files[$name]
  $entry | Add-Member -NotePropertyName targetRevision -NotePropertyValue $ExpectedRevision
  $entry | Add-Member -NotePropertyName sourceRevisionVerified -NotePropertyValue $false
  $entry | Add-Member -NotePropertyName upstreamSha256 -NotePropertyValue $null
  $entry | Add-Member -NotePropertyName upstreamDigestEvidence -NotePropertyValue 'NOT_OBTAINED'
  $observations[$name]=$entry
 }
 $tokenizer=Read-GfxBpeTokenizer -Path (Join-Path $root 'tokenizer.json') -MaxBytes 8388608 -MaxVocabularyEntries 60000 -MaxMergeEntries 60000 -MaxSpecialTokens 64
 $config=Read-GfxTokenizerConfig -Path (Join-Path $root 'tokenizer_config.json') -Tokenizer $tokenizer -MaxBytes 262144
 $configDocument=(Read-GfxQualifiedJson -Path (Join-Path $root 'tokenizer_config.json') -MaxBytes 262144).Document
 $vocabCount=Assert-GfxTokenizerVocabularyAgreement -Tokenizer $tokenizer -VocabPath (Join-Path $root 'vocab.json')
 $tokenizerJson=Read-GfxQualifiedJson -Path (Join-Path $root 'tokenizer.json') -MaxBytes 8388608
 $tokenizer | Add-Member -NotePropertyName BpeMergeList -NotePropertyValue @($tokenizerJson.Document.model.merges)
 $mergeCount=Assert-GfxTokenizerMergeAgreement -Tokenizer $tokenizer -MergesPath (Join-Path $root 'merges.txt')
 $specialEvidence=Assert-GfxSpecialTokenMapAgreement -Tokenizer $tokenizer -ConfigDocument $configDocument -SpecialMapPath (Join-Path $root 'special_tokens_map.json')
 $output=[IO.Path]::GetFullPath($OutputPath)
 $outputParent=Split-Path -Parent $output
 if(-not(Test-Path -LiteralPath $outputParent -PathType Container)){throw 'Receipt output directory must already exist.'}
 $rootPrefix=$root.TrimEnd([IO.Path]::DirectorySeparatorChar,[IO.Path]::AltDirectorySeparatorChar)+[IO.Path]::DirectorySeparatorChar
 if($output.StartsWith($rootPrefix,[StringComparison]::OrdinalIgnoreCase)){throw 'Qualification receipt must be written outside the artifact intake directory.'}
 if((Test-Path -LiteralPath $output) -and -not $ForceOutput){throw 'Receipt output already exists; use ForceOutput to replace it.'}
 $receipt=[ordered]@{
  schema='sharnou.gfx.tokenizer-artifact-receipt.v1'
  modelRepository='HuggingFaceTB/SmolLM2-135M-Instruct'
  immutableRevision=$ExpectedRevision
  createdUtc=[DateTime]::UtcNow.ToString('o')
  intakeMode='OFFLINE_LOCAL_FILES_ONLY'
  artifactEvidence=$observations
  structuralQualification=[ordered]@{
   tokenizerJson='PASS';tokenizerConfig='PASS';vocabJsonAgreement='PASS';mergesTxtAgreement='PASS';specialTokensMapAgreement='PASS'
   vocabularyCount=$tokenizer.VocabularyCount;mergeCount=$mergeCount
   specialTokenCount=$specialEvidence.specialTokenCount;additionalSpecialTokenCount=$specialEvidence.additionalSpecialTokenCount
  }
  qualificationState='LOCAL_STRUCTURE_AND_HASHES_OBSERVED_UPSTREAM_DIGESTS_NOT_PINNED'
  approval=[ordered]@{
   independentUpstreamDigestEvidenceRequired=$true
   secondReviewerRequired=$true
   artifactLockMayBeUpdated=$false
   inferenceMayBeEnabled=$false
  }
 }
 $json=ConvertTo-Json -InputObject $receipt -Depth 16
 [IO.File]::WriteAllText($output,$json,(New-Object Text.UTF8Encoding($false)))
 return [pscustomobject]@{receiptPath=$output;qualificationState=$receipt.qualificationState;artifactCount=$observations.Count;vocabularyCount=$tokenizer.VocabularyCount;mergeCount=$mergeCount;specialTokenCount=$specialEvidence.specialTokenCount}
}
Export-ModuleMember -Function Measure-GfxTokenizerArtifactBundle
