Set-StrictMode -Version 2.0
Import-Module (Join-Path $PSScriptRoot 'GfxBpeTokenizer.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'GfxSafeTensorReader.psm1') -Force
$script:GfxSafeReaderModule = Get-Module GfxSafeTensorReader

function Read-GfxPipelineJsonFile {
 param([Parameter(Mandatory=$true)][string]$Path,[long]$MaxBytes)
 $full=[IO.Path]::GetFullPath($Path)
 if(-not(Test-Path -LiteralPath $full -PathType Leaf)){throw 'Tokenizer artifact was not found.'}
 $item=Get-Item -LiteralPath $full -Force
 if(($item.Attributes -band [IO.FileAttributes]::ReparsePoint)-ne 0){throw 'Tokenizer reparse-point files are rejected.'}
 if($item.Length -lt 2 -or $item.Length -gt $MaxBytes){throw 'Tokenizer artifact length is outside its configured bound.'}
 $bytes=[IO.File]::ReadAllBytes($full)
 if($bytes.Length -ge 3 -and $bytes[0]-eq 0xEF -and $bytes[1]-eq 0xBB -and $bytes[2]-eq 0xBF){throw 'Tokenizer JSON BOM is rejected.'}
 try{$json=(New-Object Text.UTF8Encoding($false,$true)).GetString($bytes)}catch{throw 'Tokenizer artifact is not valid UTF-8.'}
 & $script:GfxSafeReaderModule {param($text) Assert-GfxNoDuplicateJsonKeys -JsonText $text} $json
 try {
  Add-Type -AssemblyName System.Web.Extensions
  $serializer=New-Object System.Web.Script.Serialization.JavaScriptSerializer
  $serializer.MaxJsonLength=[int]$MaxBytes
  $serializer.RecursionLimit=64
  $doc=$serializer.DeserializeObject($json)
 } catch { throw 'Tokenizer JSON is malformed or exceeds parser limits.' }
 return [pscustomobject]@{Document=$doc;ByteCount=[long]$bytes.Length;FullPath=$full}
}

function Get-GfxPipelineObjectEntries {
 param($Object)
 $entries=New-Object 'System.Collections.Generic.List[object]'
 if($Object -is [System.Collections.IDictionary]){
  foreach($key in $Object.Keys){$entries.Add([pscustomobject]@{Name=[string]$key;Value=$Object[$key]})}
 } else {
  foreach($property in $Object.PSObject.Properties){$entries.Add([pscustomobject]@{Name=$property.Name;Value=$property.Value})}
 }
 return $entries.ToArray()
}
function Assert-GfxPipelineKeys {
 param($Object,[string[]]$Expected,[string]$Name)
 if($null-eq $Object -or $Object -is [Array] -or $Object -is [string]){throw "$Name must be an object."}
 $actual=@(Get-GfxPipelineObjectEntries -Object $Object|ForEach-Object{$_.Name}|Sort-Object -CaseSensitive)
 $wanted=@($Expected|Sort-Object -CaseSensitive)
 if(($actual -join '|') -cne ($wanted -join '|')){throw "$Name contains missing or unsupported fields."}
}
function Assert-GfxPipelineFlag {
 param($Value,[string]$Name,[bool]$Expected)
 if($Value -isnot [bool] -or $Value -ne $Expected){throw "$Name must be $Expected for this pinned tokenizer."}
}

function Read-GfxBpeTokenizer {
 [CmdletBinding()]
 param([Parameter(Mandatory=$true)][string]$Path,[long]$MaxBytes=16777216,[int]$MaxVocabularyEntries=60000,[int]$MaxMergeEntries=60000,[int]$MaxSpecialTokens=256)
 if($MaxBytes -lt 2 -or $MaxVocabularyEntries -lt 256 -or $MaxMergeEntries -lt 0 -or $MaxSpecialTokens -lt 1){throw 'Tokenizer reader limits are invalid.'}
 $file=Read-GfxPipelineJsonFile -Path $Path -MaxBytes $MaxBytes
 $doc=$file.Document
 Assert-GfxPipelineKeys $doc @('version','truncation','padding','added_tokens','normalizer','pre_tokenizer','post_processor','decoder','model') 'Tokenizer root'
 if([string]$doc.version -cne '1.0'){throw 'Only tokenizer JSON version 1.0 is accepted.'}
 if($null-ne $doc.normalizer){throw 'This pinned model requires normalizer=null.'}
 if($null-ne $doc.post_processor){throw 'This pinned model requires post_processor=null.'}

 Assert-GfxPipelineKeys $doc.pre_tokenizer @('type','pretokenizers') 'pre_tokenizer'
 if([string]$doc.pre_tokenizer.type -cne 'Sequence' -or $doc.pre_tokenizer.pretokenizers -isnot [Array] -or $doc.pre_tokenizer.pretokenizers.Count -ne 2){throw 'Pre-tokenizer must be the pinned two-stage sequence.'}
 $digits=$doc.pre_tokenizer.pretokenizers[0]
 Assert-GfxPipelineKeys $digits @('type','individual_digits') 'Digits pre-tokenizer'
 if([string]$digits.type -cne 'Digits'){throw 'First pre-tokenizer must be Digits.'}
 Assert-GfxPipelineFlag $digits.individual_digits 'Digits.individual_digits' $true
 $byte=$doc.pre_tokenizer.pretokenizers[1]
 Assert-GfxPipelineKeys $byte @('type','add_prefix_space','trim_offsets','use_regex') 'ByteLevel pre-tokenizer'
 if([string]$byte.type -cne 'ByteLevel'){throw 'Second pre-tokenizer must be ByteLevel.'}
 Assert-GfxPipelineFlag $byte.add_prefix_space 'ByteLevel.add_prefix_space' $false
 Assert-GfxPipelineFlag $byte.trim_offsets 'ByteLevel.trim_offsets' $true
 Assert-GfxPipelineFlag $byte.use_regex 'ByteLevel.use_regex' $true
 Assert-GfxPipelineKeys $doc.decoder @('type','add_prefix_space','trim_offsets','use_regex') 'ByteLevel decoder'
 if([string]$doc.decoder.type -cne 'ByteLevel'){throw 'Decoder must be ByteLevel.'}
 Assert-GfxPipelineFlag $doc.decoder.add_prefix_space 'Decoder.add_prefix_space' $true
 Assert-GfxPipelineFlag $doc.decoder.trim_offsets 'Decoder.trim_offsets' $true
 Assert-GfxPipelineFlag $doc.decoder.use_regex 'Decoder.use_regex' $true

 $model=$doc.model
 Assert-GfxPipelineKeys $model @('type','dropout','unk_token','continuing_subword_prefix','end_of_word_suffix','fuse_unk','byte_fallback','ignore_merges','vocab','merges') 'BPE model'
 if([string]$model.type -cne 'BPE'){throw 'Only BPE tokenizer models are accepted.'}
 foreach($field in @('dropout','unk_token','continuing_subword_prefix','end_of_word_suffix')){if($null-ne $model.$field){throw "Unsupported BPE option '$field'."}}
 Assert-GfxPipelineFlag $model.fuse_unk 'BPE.fuse_unk' $false
 Assert-GfxPipelineFlag $model.byte_fallback 'BPE.byte_fallback' $false
 Assert-GfxPipelineFlag $model.ignore_merges 'BPE.ignore_merges' $false
 if($null-eq $model.vocab -or $model.vocab -is [Array] -or $model.vocab -is [string]){throw 'BPE vocabulary must be an object.'}
 $props=@(Get-GfxPipelineObjectEntries -Object $model.vocab)
 if($props.Count -lt 256 -or $props.Count -gt $MaxVocabularyEntries){throw ('Vocabulary entry count {0} is outside bounds; parsed object type={1}.' -f $props.Count,$model.vocab.GetType().FullName)}
 $idSet=New-Object 'System.Collections.Generic.HashSet[int]'
 foreach($p in $props){
  if([string]::IsNullOrEmpty($p.Name) -or $p.Name.Length -gt 1024){throw 'Vocabulary token is empty or too long.'}
  if($p.Value -isnot [int] -and $p.Value -isnot [long]){throw 'Vocabulary token ID must be an integer.'}
  $id=[long]$p.Value
  if($id -lt 0 -or $id -gt [int]::MaxValue -or -not $idSet.Add([int]$id)){throw 'Vocabulary IDs are invalid or duplicated.'}
 }
 for($i=0;$i -lt $idSet.Count;$i++){if(-not $idSet.Contains($i)){throw "Vocabulary IDs are not contiguous; missing $i."}}
 if($model.merges -isnot [Array] -or $model.merges.Count -gt $MaxMergeEntries){throw 'BPE merges must be a bounded array.'}
 foreach($merge in $model.merges){
  if($merge -isnot [string] -or $merge.Length -lt 3 -or $merge.Length -gt 2049){throw 'BPE merge is malformed or too long.'}
  $space=$merge.IndexOf(' ')
  if($space -le 0 -or $space -eq $merge.Length-1 -or $merge.IndexOf(' ',$space+1) -ge 0){throw 'BPE merge must contain exactly two symbols.'}
 }
 $bpe=New-GfxBpeTokenizer -Vocab $model.vocab -Merges @($model.merges)

 if($doc.added_tokens -isnot [Array] -or $doc.added_tokens.Count -gt $MaxSpecialTokens){throw 'Added-token table is not a bounded array.'}
 $specialMap=New-Object 'System.Collections.Generic.Dictionary[string,int]' ([StringComparer]::Ordinal)
 $specialIds=New-Object 'System.Collections.Generic.HashSet[int]'
 $specials=New-Object 'System.Collections.Generic.List[object]'
 foreach($token in $doc.added_tokens){
  Assert-GfxPipelineKeys $token @('id','content','single_word','lstrip','rstrip','normalized','special') 'Added-token record'
  if($token.id -isnot [int] -and $token.id -isnot [long]){throw 'Added-token ID must be integer.'}
  $id=[long]$token.id
  if($id -lt 0 -or $id -gt [int]::MaxValue -or -not $idSet.Contains([int]$id)){throw 'Added-token ID is outside vocabulary.'}
  if($token.content -isnot [string] -or $token.content.Length -eq 0 -or $token.content.Length -gt 256){throw 'Added-token content is empty or too long.'}
  Assert-GfxPipelineFlag $token.special 'AddedToken.special' $true
  foreach($flag in @('single_word','lstrip','rstrip','normalized')){Assert-GfxPipelineFlag $token.$flag "AddedToken.$flag" $false}
  if($specialMap.ContainsKey($token.content) -or -not $specialIds.Add([int]$id)){throw 'Added-token content or ID is duplicated.'}
  if(-not $bpe.Vocabulary.ContainsKey($token.content) -or $bpe.Vocabulary[$token.content] -ne [int]$id){throw 'Added-token record does not match vocabulary.'}
  $specialMap.Add($token.content,[int]$id)
  $specials.Add([pscustomobject]@{content=$token.content;id=[int]$id})
 }
 $sorted=@($specials.ToArray()|Sort-Object @{Expression={$_.content.Length};Descending=$true},@{Expression={$_.content};Descending=$false})
 return [pscustomobject]@{Bpe=$bpe;SpecialTokens=$sorted;SourcePath=$file.FullPath;SourceBytes=$file.ByteCount;VocabularyCount=$props.Count;MergeCount=$model.merges.Count;SpecialTokenCount=$specials.Count;Normalizer='NONE';PreTokenizer='Digits(individual_digits=true)->ByteLevel(add_prefix_space=false,use_regex=true)';Decoder='ByteLevel';ChatTemplateExecution='NOT_IMPLEMENTED'}
}

function Read-GfxTokenizerConfig {
 [CmdletBinding()]
 param([Parameter(Mandatory=$true)][string]$Path,[Parameter(Mandatory=$true)]$Tokenizer,[long]$MaxBytes=262144)
 $file=Read-GfxPipelineJsonFile -Path $Path -MaxBytes $MaxBytes
 $doc=$file.Document
 if([string]$doc.tokenizer_class -cne 'GPT2Tokenizer'){throw 'Tokenizer config class must be GPT2Tokenizer.'}
 if($doc.vocab_size -isnot [int] -and $doc.vocab_size -isnot [long]){throw 'Tokenizer config vocab_size must be an integer.'}
 if([long]$doc.vocab_size -ne $Tokenizer.VocabularyCount){throw 'Tokenizer-config vocabulary size disagrees with tokenizer.json.'}
 Assert-GfxPipelineFlag $doc.add_prefix_space 'TokenizerConfig.add_prefix_space' $false
 if($null-eq $doc.added_tokens_decoder -or $doc.added_tokens_decoder -is [Array]){throw 'added_tokens_decoder must be an object.'}
 $entries=@(Get-GfxPipelineObjectEntries -Object $doc.added_tokens_decoder)
 if($entries.Count -ne $Tokenizer.SpecialTokenCount){throw 'Tokenizer-config added-token count disagrees with tokenizer.json.'}
 foreach($entry in $entries){
  if($entry.Name -notmatch '^(0|[1-9][0-9]*)$'){throw 'Added-token decoder key is not a canonical ID.'}
  Assert-GfxPipelineKeys $entry.Value @('content','lstrip','normalized','rstrip','single_word','special') 'Tokenizer-config added token'
  $match=@($Tokenizer.SpecialTokens|Where-Object{$_.id -eq [int]$entry.Name})
  if($match.Count -ne 1 -or [string]$entry.Value.content -cne [string]$match[0].content){throw 'Tokenizer-config added-token content or ID disagrees.'}
  foreach($flag in @('lstrip','normalized','rstrip','single_word')){Assert-GfxPipelineFlag $entry.Value.$flag "TokenizerConfig.$flag" $false}
  Assert-GfxPipelineFlag $entry.Value.special 'TokenizerConfig.special' $true
 }
 if($doc.chat_template -isnot [string] -or $doc.chat_template.Length -gt 65536){throw 'Chat template must be a bounded string.'}
 return [pscustomobject]@{SourcePath=$file.FullPath;SourceBytes=$file.ByteCount;TokenizerClass=[string]$doc.tokenizer_class;VocabularySize=[int]$doc.vocab_size;ModelMaxLength=$doc.model_max_length;ChatTemplate=$doc.chat_template;ChatTemplateExecution='NOT_IMPLEMENTED_UNTRUSTED_TEMPLATE_DATA'}
}

function Get-GfxByteLevelSegments {
 [CmdletBinding()]
 param([Parameter(Mandatory=$true)][AllowEmptyString()][string]$Text)
 if($Text.Length -eq 0){return ,([string[]]@())}
 $pre=New-Object 'System.Collections.Generic.List[string]'
 $digits=New-Object regex('\p{N}',[System.Text.RegularExpressions.RegexOptions]::CultureInvariant)
 $cursor=0
 foreach($d in $digits.Matches($Text)){
  if($d.Index -gt $cursor){$pre.Add($Text.Substring($cursor,$d.Index-$cursor))}
  $pre.Add($d.Value);$cursor=$d.Index+$d.Length
 }
 if($cursor -lt $Text.Length){$pre.Add($Text.Substring($cursor))}
 $pattern=New-Object regex("(?i:'s|'t|'re|'ve|'m|'ll|'d)| ?\p{L}+| ?\p{N}| ?[^\s\p{L}\p{N}]+|\s+(?!\S)|\s+",[System.Text.RegularExpressions.RegexOptions]::CultureInvariant)
 $output=New-Object 'System.Collections.Generic.List[string]'
 foreach($segment in $pre){
  $position=0
  foreach($m in $pattern.Matches($segment)){
   if($m.Length -eq 0 -or $m.Index -ne $position){throw 'ByteLevel pre-tokenizer did not cover a contiguous input span.'}
   $output.Add($m.Value);$position+=$m.Length
  }
  if($position -ne $segment.Length){throw 'ByteLevel pre-tokenizer left unmatched input.'}
 }
 return ,$output.ToArray()
}

function Get-GfxTokenizerTokenIds {
 [CmdletBinding()]
 param([Parameter(Mandatory=$true)]$Tokenizer,[Parameter(Mandatory=$true)][AllowEmptyString()][string]$Text,[switch]$RecognizeSpecialTokens,[int]$MaxInputCharacters=32768,[int]$MaxOutputTokens=32768)
 if($Text.Length -gt $MaxInputCharacters){throw 'Tokenizer input exceeds its character cap.'}
 $ids=New-Object 'System.Collections.Generic.List[int]'
 $pieces=New-Object 'System.Collections.Generic.List[object]'
 if(-not $RecognizeSpecialTokens -or $Tokenizer.SpecialTokens.Count -eq 0){
  $pieces.Add([pscustomobject]@{IsSpecial=$false;Text=$Text;Id=-1})
 } else {
  $cursor=0
  while($cursor -lt $Text.Length){
   $bestPosition=[int]::MaxValue;$best=$null
   foreach($special in $Tokenizer.SpecialTokens){
    $at=$Text.IndexOf([string]$special.content,$cursor,[StringComparison]::Ordinal)
    if($at -ge 0 -and ($at -lt $bestPosition -or ($at -eq $bestPosition -and ($null-eq $best -or $special.content.Length -gt $best.content.Length)))){$bestPosition=$at;$best=$special}
   }
   if($null-eq $best){$pieces.Add([pscustomobject]@{IsSpecial=$false;Text=$Text.Substring($cursor);Id=-1});break}
   if($bestPosition -gt $cursor){$pieces.Add([pscustomobject]@{IsSpecial=$false;Text=$Text.Substring($cursor,$bestPosition-$cursor);Id=-1})}
   $pieces.Add([pscustomobject]@{IsSpecial=$true;Text=[string]$best.content;Id=[int]$best.id})
   $cursor=$bestPosition+$best.content.Length
  }
 }
 foreach($piece in $pieces){
  if($piece.IsSpecial){$ids.Add([int]$piece.Id)}
  else{
   foreach($segment in (Get-GfxByteLevelSegments -Text $piece.Text)){
    $part=Get-GfxBpeTokenIds -Tokenizer $Tokenizer.Bpe -PretokenizedSegment $segment
    $ids.AddRange([int[]]$part)
   }
  }
  if($ids.Count -gt $MaxOutputTokens){throw 'Tokenizer output exceeds its token cap.'}
 }
 return ,$ids.ToArray()
}
function ConvertFrom-GfxTokenizerTokenIds {
 param([Parameter(Mandatory=$true)]$Tokenizer,[Parameter(Mandatory=$true)][int[]]$TokenIds)
 return ConvertFrom-GfxBpeTokenIds -Tokenizer $Tokenizer.Bpe -TokenIds $TokenIds
}
Export-ModuleMember -Function Read-GfxBpeTokenizer,Read-GfxTokenizerConfig,Get-GfxByteLevelSegments,Get-GfxTokenizerTokenIds,ConvertFrom-GfxTokenizerTokenIds
