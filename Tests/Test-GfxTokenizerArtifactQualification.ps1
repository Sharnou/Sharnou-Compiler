[CmdletBinding()]param()
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2.0
$root=Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'Tools\DevAgent\GfxBpeTokenizer.psm1') -Force
Import-Module (Join-Path $root 'Tools\DevAgent\GfxTokenizerArtifactQualification.psm1') -Force
$script:Passed=0;$script:Failed=0
function Assert-Intake {param([bool]$Ok,[string]$Name)if($Ok){$script:Passed++;Write-Host "PASS: $Name"}else{$script:Failed++;Write-Host "FAIL: $Name"}}
function Reject-Intake {param([scriptblock]$Action,[string]$Name)$bad=$false;try{& $Action}catch{$bad=$true};Assert-Intake $bad $Name}
function Get-TestByteAlphabetSymbol {
 param([byte]$Value)
 if(($Value -ge 33 -and $Value -le 126)-or($Value -ge 161 -and $Value -le 172)-or($Value -ge 174 -and $Value -le 255)){return [string][char]$Value}
 return [string][char](256+$Value)
}

$temp=Join-Path ([IO.Path]::GetTempPath()) ('sharnou-artifact-intake-'+[guid]::NewGuid().ToString('N'))
$bundle=Join-Path $temp 'bundle'
[IO.Directory]::CreateDirectory($bundle)|Out-Null
$utf8=New-Object Text.UTF8Encoding($false)
$newline=[Environment]::NewLine
try {
 $vocab=New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::Ordinal)
 for($i=0;$i -lt 256;$i++){$symbol=Get-TestByteAlphabetSymbol -Value ([byte]$i);$vocab.Add($symbol,[object]$i)}
 $special='<|special|>';$vocab.Add($special,[object]256)
 $added=@([ordered]@{id=256;content=$special;single_word=$false;lstrip=$false;rstrip=$false;normalized=$false;special=$true})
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
 $tokenConfig=[ordered]@{
  tokenizer_class='GPT2Tokenizer';vocab_size=257;add_prefix_space=$false;model_max_length=2048
  added_tokens_decoder=[ordered]@{'256'=[ordered]@{content=$special;lstrip=$false;normalized=$false;rstrip=$false;single_word=$false;special=$true}}
  bos_token=$special;eos_token=$special;pad_token=$special;unk_token=$special;chat_template='{{ messages }}'
 }
 $specialMap=[ordered]@{
  additional_special_tokens=@($special)
  bos_token=[ordered]@{content=$special;lstrip=$false;normalized=$false;rstrip=$false;single_word=$false}
  eos_token=[ordered]@{content=$special;lstrip=$false;normalized=$false;rstrip=$false;single_word=$false}
  pad_token=[ordered]@{content=$special;lstrip=$false;normalized=$false;rstrip=$false;single_word=$false}
  unk_token=[ordered]@{content=$special;lstrip=$false;normalized=$false;rstrip=$false;single_word=$false}
 }
 [IO.File]::WriteAllText((Join-Path $bundle 'tokenizer.json'),(ConvertTo-Json -InputObject $tokenizerDoc -Depth 24),$utf8)
 [IO.File]::WriteAllText((Join-Path $bundle 'tokenizer_config.json'),(ConvertTo-Json -InputObject $tokenConfig -Depth 12),$utf8)
 [IO.File]::WriteAllText((Join-Path $bundle 'vocab.json'),(ConvertTo-Json -InputObject $vocab -Depth 4),$utf8)
 [IO.File]::WriteAllText((Join-Path $bundle 'merges.txt'),('#version: 0.2'+$newline),$utf8)
 [IO.File]::WriteAllText((Join-Path $bundle 'special_tokens_map.json'),(ConvertTo-Json -InputObject $specialMap -Depth 8),$utf8)
 $receiptPath=Join-Path $temp 'receipt.json'
 $result=Measure-GfxTokenizerArtifactBundle -ArtifactRoot $bundle -OutputPath $receiptPath
 $receipt=Get-Content -Raw -LiteralPath $receiptPath|ConvertFrom-Json
 Assert-Intake ($result.artifactCount -eq 5 -and $result.vocabularyCount -eq 257 -and $result.specialTokenCount -eq 1) 'all five offline artifacts are structurally cross-qualified'
 Assert-Intake ($receipt.qualificationState -eq 'LOCAL_STRUCTURE_AND_HASHES_OBSERVED_UPSTREAM_DIGESTS_NOT_PINNED') 'receipt cannot claim upstream digest qualification'
 Assert-Intake ($receipt.approval.artifactLockMayBeUpdated -eq $false -and $receipt.approval.inferenceMayBeEnabled -eq $false) 'receipt cannot update artifact lock or enable inference'
 Assert-Intake ($receipt.artifactEvidence.'tokenizer.json'.sha256 -match '^[0-9a-f]{64}$' -and $receipt.artifactEvidence.'tokenizer.json'.byteCount -gt 0) 'local SHA-256 and exact byte count are captured'
 Reject-Intake { Measure-GfxTokenizerArtifactBundle -ArtifactRoot $bundle -OutputPath $receiptPath } 'existing receipt is not overwritten without explicit ForceOutput'
 Reject-Intake { Measure-GfxTokenizerArtifactBundle -ArtifactRoot $bundle -OutputPath (Join-Path $bundle 'receipt.json') -ForceOutput } 'receipt output inside artifact source directory is rejected'

 $badVocab=New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::Ordinal)
 foreach($entry in $vocab.GetEnumerator()){$badVocab.Add($entry.Key,$entry.Value)}
 $badVocab['a']=[object]200
 [IO.File]::WriteAllText((Join-Path $bundle 'vocab.json'),(ConvertTo-Json -InputObject $badVocab -Depth 4),$utf8)
 Reject-Intake { Measure-GfxTokenizerArtifactBundle -ArtifactRoot $bundle -OutputPath (Join-Path $temp 'bad-vocab.json') } 'separate vocab.json mismatch is rejected'
 [IO.File]::WriteAllText((Join-Path $bundle 'vocab.json'),(ConvertTo-Json -InputObject $vocab -Depth 4),$utf8)
 [IO.File]::WriteAllText((Join-Path $bundle 'merges.txt'),('#version: 0.2'+$newline+'not-a-pair'+$newline),$utf8)
 Reject-Intake { Measure-GfxTokenizerArtifactBundle -ArtifactRoot $bundle -OutputPath (Join-Path $temp 'bad-merges.json') } 'merge-table mismatch is rejected'
 [IO.File]::WriteAllText((Join-Path $bundle 'merges.txt'),('#version: 0.2'+$newline),$utf8)
 $badMap=[ordered]@{
  additional_special_tokens=@($special)
  bos_token=[ordered]@{content='unknown';lstrip=$false;normalized=$false;rstrip=$false;single_word=$false}
  eos_token=$specialMap.eos_token;pad_token=$specialMap.pad_token;unk_token=$specialMap.unk_token
 }
 [IO.File]::WriteAllText((Join-Path $bundle 'special_tokens_map.json'),(ConvertTo-Json -InputObject $badMap -Depth 8),$utf8)
 Reject-Intake { Measure-GfxTokenizerArtifactBundle -ArtifactRoot $bundle -OutputPath (Join-Path $temp 'bad-specials.json') } 'special-token map mismatch is rejected'
 [IO.File]::WriteAllText((Join-Path $bundle 'special_tokens_map.json'),(ConvertTo-Json -InputObject $specialMap -Depth 8),$utf8)
 [IO.File]::WriteAllText((Join-Path $bundle 'vocab.json'),'{"x":1,"x":2}',$utf8)
 Reject-Intake { Measure-GfxTokenizerArtifactBundle -ArtifactRoot $bundle -OutputPath (Join-Path $temp 'duplicate-vocab.json') } 'duplicate JSON keys in vocab.json are rejected'
 [IO.File]::WriteAllText((Join-Path $bundle 'vocab.json'),(ConvertTo-Json -InputObject $vocab -Depth 4),$utf8)
 Remove-Item -LiteralPath (Join-Path $bundle 'merges.txt') -Force
 Reject-Intake { Measure-GfxTokenizerArtifactBundle -ArtifactRoot $bundle -OutputPath (Join-Path $temp 'missing.json') } 'missing artifact is rejected'
} finally {
 Remove-Item -LiteralPath $temp -Recurse -Force
}
Write-Host ''
Write-Host ("DGA-GFX-0.5E artifact qualification tests: {0} passed; {1} failed; {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
if($script:Failed -ne 0){exit 1}
exit 0
