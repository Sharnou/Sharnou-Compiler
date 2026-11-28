[CmdletBinding()]param()
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2.0
$root=Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'Tools\DevAgent\GfxBpeTokenizer.psm1') -Force
$script:Passed=0;$script:Failed=0
function Assert-Bpe {param([bool]$Ok,[string]$Name)if($Ok){$script:Passed++;Write-Host "PASS: $Name"}else{$script:Failed++;Write-Host "FAIL: $Name"}}
function Reject-Bpe {param([scriptblock]$Action,[string]$Name)$bad=$false;try{& $Action}catch{$bad=$true};Assert-Bpe $bad $Name}
$v=[pscustomobject]@{'h'=0;'e'=1;'l'=2;'o'=3;'he'=4;'ll'=5;'hell'=6;'hello'=7}
$t=New-GfxBpeTokenizer -Vocab $v -Merges @('h e','l l','he ll','hell o')
$ids=Get-GfxBpeTokenIds -Tokenizer $t -PretokenizedSegment 'hello'
Assert-Bpe ($ids.Count -eq 1 -and $ids[0] -eq 7) 'ranked BPE merges resolve to expected vocabulary ID'
Assert-Bpe ((ConvertFrom-GfxBpeTokenIds -Tokenizer $t -TokenIds $ids) -ceq 'hello') 'BPE decoder reconstructs UTF-8 text'
$bv=New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::Ordinal)
for($i=0;$i -lt 256;$i++){$sym=ConvertTo-GfxByteAlphabet -Bytes ([byte[]]@([byte]$i));$bv.Add($sym,[object]$i)}
$bt=New-GfxBpeTokenizer -Vocab $bv -Merges @()
$sample='Sharnou graphics: Cairo / '+[string][char]0x4E16+[string][char]0x754C
$round=ConvertFrom-GfxBpeTokenIds -Tokenizer $bt -TokenIds (Get-GfxBpeTokenIds -Tokenizer $bt -PretokenizedSegment $sample)
Assert-Bpe ($round -ceq $sample) 'multibyte Unicode survives reversible GPT-2 byte mapping'
Assert-Bpe ((Get-GfxBpeTokenIds -Tokenizer $t -PretokenizedSegment '').Count -eq 0) 'empty segment emits no token IDs'
Reject-Bpe {New-GfxBpeTokenizer -Vocab ([pscustomobject]@{'a'='bad'}) -Merges @()} 'non-integer vocabulary IDs rejected'
Reject-Bpe {New-GfxBpeTokenizer -Vocab ([pscustomobject]@{'a'=0}) -Merges @('a')} 'malformed merge pair rejected'
Reject-Bpe {Get-GfxBpeTokenIds -Tokenizer $t -PretokenizedSegment 'z'} 'missing vocabulary symbol rejected'
$dup=New-GfxBpeTokenizer -Vocab ([pscustomobject]@{'a'=1;'b'=1}) -Merges @()
Reject-Bpe {ConvertFrom-GfxBpeTokenIds -Tokenizer $dup -TokenIds @(1)} 'duplicate vocabulary IDs rejected during decode'
Reject-Bpe {ConvertFrom-GfxBpeTokenIds -Tokenizer $t -TokenIds @(999)} 'unknown token ID rejected'
Write-Host ("DGA-GFX-0.5C BPE tests: {0} passed; {1} failed; {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
if($script:Failed -ne 0){exit 1};exit 0
