[CmdletBinding()]param()
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2.0
$root=Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'Tools\DevAgent\GfxBpeTokenizer.psm1') -Force
Import-Module (Join-Path $root 'Tools\DevAgent\GfxTokenizerPipeline.psm1') -Force
$script:Passed=0;$script:Failed=0
function Assert-Pipeline {param([bool]$Ok,[string]$Name)if($Ok){$script:Passed++;Write-Host "PASS: $Name"}else{$script:Failed++;Write-Host "FAIL: $Name"}}
function Reject-Pipeline {param([scriptblock]$Action,[string]$Name)$bad=$false;try{& $Action}catch{$bad=$true};Assert-Pipeline $bad $Name}

$temp=Join-Path ([IO.Path]::GetTempPath()) ('sharnou-tokenizer-'+[guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($temp)|Out-Null
$utf8=New-Object Text.UTF8Encoding($false)
try {
 $vocab=New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::Ordinal)
 for($i=0;$i -lt 256;$i++){
  $symbol=ConvertTo-GfxByteAlphabet -Bytes ([byte[]]@([byte]$i))
  $vocab.Add($symbol,[object]$i)
 }
 $vocab.Add('<|im',[object]256)
 $vocab.Add('<|im_start|>',[object]257)
 $added=@(
  [ordered]@{id=256;content='<|im';single_word=$false;lstrip=$false;rstrip=$false;normalized=$false;special=$true},
  [ordered]@{id=257;content='<|im_start|>';single_word=$false;lstrip=$false;rstrip=$false;normalized=$false;special=$true}
 )
 $tokenizerDoc=[ordered]@{
  version='1.0';truncation=$null;padding=$null;added_tokens=$added;normalizer=$null
  pre_tokenizer=[ordered]@{type='Sequence';pretokenizers=@(
   [ordered]@{type='Digits';individual_digits=$true},
   [ordered]@{type='ByteLevel';add_prefix_space=$false;trim_offsets=$true;use_regex=$true}
  )}
  post_processor=$null
  decoder=[ordered]@{type='ByteLevel';add_prefix_space=$true;trim_offsets=$true;use_regex=$true}
  model=[ordered]@{type='BPE';dropout=$null;unk_token=$null;continuing_subword_prefix=$null;end_of_word_suffix=$null;fuse_unk=$false;byte_fallback=$false;ignore_merges=$false;vocab=$vocab;merges=@()}
 }
 $configDoc=[ordered]@{
  add_prefix_space=$false
  added_tokens_decoder=[ordered]@{
   '256'=[ordered]@{content='<|im';lstrip=$false;normalized=$false;rstrip=$false;single_word=$false;special=$true}
   '257'=[ordered]@{content='<|im_start|>';lstrip=$false;normalized=$false;rstrip=$false;single_word=$false;special=$true}
  }
  additional_special_tokens=@('<|im','<|im_start|>')
  bos_token='<|im_start|>';eos_token='<|im_start|>';pad_token='<|im_start|>';unk_token=$null
  tokenizer_class='GPT2Tokenizer';vocab_size=258;model_max_length=2048
  chat_template='{{ messages }}'
 }
 $tokenPath=Join-Path $temp 'tokenizer.json'
 $configPath=Join-Path $temp 'tokenizer_config.json'
 [IO.File]::WriteAllText($tokenPath,(ConvertTo-Json -InputObject $tokenizerDoc -Depth 24),$utf8)
 [IO.File]::WriteAllText($configPath,(ConvertTo-Json -InputObject $configDoc -Depth 12),$utf8)

 $tokenizer=Read-GfxBpeTokenizer -Path $tokenPath
 $config=Read-GfxTokenizerConfig -Path $configPath -Tokenizer $tokenizer
 Assert-Pipeline ($tokenizer.VocabularyCount -eq 258 -and $tokenizer.SpecialTokenCount -eq 2 -and $tokenizer.MergeCount -eq 0) 'bounded tokenizer JSON loader validates vocabulary, merges and special-token records'
 Assert-Pipeline ($config.TokenizerClass -eq 'GPT2Tokenizer' -and $config.VocabularySize -eq 258 -and $config.ChatTemplateExecution -like 'NOT_IMPLEMENTED*') 'tokenizer config is cross-checked while chat template remains inert'

 $segments=Get-GfxByteLevelSegments -Text "Let's 207!"
 Assert-Pipeline (($segments -join '|') -eq "Let|'s| |2|0|7|!") 'Digits individual isolation precedes GPT-2 ByteLevel regex segmentation'
 $plain=Get-GfxTokenizerTokenIds -Tokenizer $tokenizer -Text 'x<|im_start|>y'
 $plainText=ConvertFrom-GfxTokenizerTokenIds -Tokenizer $tokenizer -TokenIds $plain
 Assert-Pipeline ($plainText -ceq 'x<|im_start|>y' -and $plain -notcontains 257 -and $plain -notcontains 256) 'special-token-looking user text is ordinary text by default'
 $special=Get-GfxTokenizerTokenIds -Tokenizer $tokenizer -Text 'x<|im_start|>y' -RecognizeSpecialTokens
 $specialText=ConvertFrom-GfxTokenizerTokenIds -Tokenizer $tokenizer -TokenIds $special
 Write-Host ('SPECIAL DEBUG ids={0}; decoded=[{1}]; specials={2}' -f ($special -join ','),$specialText,(($tokenizer.SpecialTokens|ForEach-Object{$_.content+'='+$_.id}) -join ';'))
 Assert-Pipeline ($special -contains 257 -and $special -notcontains 256 -and $specialText -ceq 'x<|im_start|>y') 'explicit recognition selects the longest matching special token and round-trips'
 Assert-Pipeline ((Get-GfxTokenizerTokenIds -Tokenizer $tokenizer -Text '').Count -eq 0) 'empty input produces an empty token sequence'
 Reject-Pipeline { Get-GfxTokenizerTokenIds -Tokenizer $tokenizer -Text ('x'*50) -MaxInputCharacters 10 } 'input character cap is enforced'
 Reject-Pipeline { Get-GfxTokenizerTokenIds -Tokenizer $tokenizer -Text 'hello' -MaxOutputTokens 2 } 'output token cap is enforced'

 $duplicate=Join-Path $temp 'duplicate.json'
 [IO.File]::WriteAllText($duplicate,'{"x":1,"x":2}',$utf8)
 Reject-Pipeline { Read-GfxBpeTokenizer -Path $duplicate } 'duplicate JSON property names are rejected before ConvertFrom-Json'
 $badDoc=$tokenizerDoc
 $badDoc.pre_tokenizer=[ordered]@{type='WhitespaceSplit'}
 $badPath=Join-Path $temp 'bad-pretokenizer.json'
 [IO.File]::WriteAllText($badPath,(ConvertTo-Json -InputObject $badDoc -Depth 24),$utf8)
 Reject-Pipeline { Read-GfxBpeTokenizer -Path $badPath } 'unsupported pre-tokenizer configuration fails closed'
 $badConfig=$configDoc
 $badConfig.vocab_size=999
 $badConfigPath=Join-Path $temp 'bad-config.json'
 [IO.File]::WriteAllText($badConfigPath,(ConvertTo-Json -InputObject $badConfig -Depth 12),$utf8)
 Reject-Pipeline { Read-GfxTokenizerConfig -Path $badConfigPath -Tokenizer $tokenizer } 'tokenizer-config vocabulary mismatch is rejected'
} finally {
 Remove-Item -LiteralPath $temp -Recurse -Force
}
Write-Host ''
Write-Host ("DGA-GFX-0.5D tokenizer pipeline tests: {0} passed; {1} failed; {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
if($script:Failed -ne 0){exit 1}
exit 0
