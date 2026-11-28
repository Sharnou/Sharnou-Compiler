Set-StrictMode -Version 2.0
function ConvertTo-GfxByteAlphabet {
 param([Parameter(Mandatory=$true)][byte[]]$Bytes)
 $b=New-Object Text.StringBuilder
 foreach($v in $Bytes){if(($v -ge 33 -and $v -le 126)-or($v -ge 161 -and $v -le 172)-or($v -ge 174 -and $v -le 255)){[void]$b.Append([char]$v)}else{[void]$b.Append([char](256+$v))}}
 return $b.ToString()
}
function ConvertFrom-GfxByteAlphabet {
 param([Parameter(Mandatory=$true)][string]$Text)
 $b=New-Object 'System.Collections.Generic.List[byte]'
 foreach($c in $Text.ToCharArray()){$n=[int]$c;if(($n -ge 33 -and $n -le 126)-or($n -ge 161 -and $n -le 172)-or($n -ge 174 -and $n -le 255)){$v=$n}elseif($n -ge 256 -and $n -le 511){$v=$n-256}else{throw 'Invalid GPT-2 byte alphabet symbol.'};$b.Add([byte]$v)}
 return ,$b.ToArray()
}
function New-GfxBpeTokenizer {
 param([Parameter(Mandatory=$true)]$Vocab,[Parameter(Mandatory=$true)][AllowEmptyCollection()][object[]]$Merges)
 if($null -eq $Vocab -or $Vocab -is [Array] -or $Vocab -is [string]){throw 'Vocabulary must be an object.'}
 $vm=New-Object 'System.Collections.Generic.Dictionary[string,int]' ([StringComparer]::Ordinal)
 if($Vocab -is [System.Collections.IDictionary]){$entries=@($Vocab.GetEnumerator())}else{$entries=@($Vocab.PSObject.Properties)}
 foreach($p in $entries){if($Vocab -is [System.Collections.IDictionary]){$name=[string]$p.Key;$value=$p.Value}else{$name=$p.Name;$value=$p.Value};if($value -isnot [int] -and $value -isnot [long]){throw 'Vocabulary IDs must be integers.'};$id=[long]$value;if($id -lt 0 -or $id -gt [int]::MaxValue){throw 'Vocabulary ID out of range.'};$vm.Add($name,[int]$id)}
 if($vm.Count -eq 0){throw 'Vocabulary is empty.'}
 $rm=New-Object 'System.Collections.Generic.Dictionary[string,int]' ([StringComparer]::Ordinal)
 for($i=0;$i -lt $Merges.Count;$i++){$parts=([string]$Merges[$i]).Split(@(' '),[StringSplitOptions]::None);if($parts.Count -ne 2 -or !$parts[0] -or !$parts[1]){throw 'Malformed BPE merge.'};$key=$parts[0]+[char]0+$parts[1];$rm.Add($key,$i)}
 return [pscustomobject]@{Vocabulary=$vm;MergeRanks=$rm}
}
function Get-GfxBpeTokenIds {
 param([Parameter(Mandatory=$true)]$Tokenizer,[Parameter(Mandatory=$true)][AllowEmptyString()][string]$PretokenizedSegment)
 $utf8=New-Object Text.UTF8Encoding($false,$true);$bytes=$utf8.GetBytes($PretokenizedSegment);if($bytes.Length -eq 0){return ,([int[]]@())}
 $symbols=New-Object 'System.Collections.Generic.List[string]';$alphabet=ConvertTo-GfxByteAlphabet -Bytes $bytes;foreach($c in $alphabet.ToCharArray()){$symbols.Add([string]$c)}
 while($symbols.Count -gt 1){$rank=[int]::MaxValue;$best=$null;for($i=0;$i -lt $symbols.Count-1;$i++){$key=$symbols[$i]+[char]0+$symbols[$i+1];if($Tokenizer.MergeRanks.ContainsKey($key)-and $Tokenizer.MergeRanks[$key] -lt $rank){$rank=$Tokenizer.MergeRanks[$key];$best=$key}};if($null -eq $best){break};$pair=$best.Split([char]0);$next=New-Object 'System.Collections.Generic.List[string]';for($i=0;$i -lt $symbols.Count;$i++){if($i -lt $symbols.Count-1 -and $symbols[$i] -ceq $pair[0] -and $symbols[$i+1] -ceq $pair[1]){$next.Add($symbols[$i]+$symbols[$i+1]);$i++}else{$next.Add($symbols[$i])}};$symbols=$next}
 $ids=New-Object 'System.Collections.Generic.List[int]';foreach($s in $symbols){if(!$Tokenizer.Vocabulary.ContainsKey($s)){throw 'BPE symbol is absent from vocabulary.'};$ids.Add($Tokenizer.Vocabulary[$s])};return ,$ids.ToArray()
}
function ConvertFrom-GfxBpeTokenIds {
 param([Parameter(Mandatory=$true)]$Tokenizer,[Parameter(Mandatory=$true)][int[]]$TokenIds)
 $reverse=New-Object 'System.Collections.Generic.Dictionary[int,string]';foreach($e in $Tokenizer.Vocabulary.GetEnumerator()){if($reverse.ContainsKey($e.Value)){throw 'Duplicate vocabulary IDs make decoding ambiguous.'};$reverse.Add($e.Value,$e.Key)}
 $b=New-Object Text.StringBuilder;foreach($id in $TokenIds){if(!$reverse.ContainsKey($id)){throw 'Unknown token ID.'};[void]$b.Append($reverse[$id])};$bytes=ConvertFrom-GfxByteAlphabet -Text $b.ToString();$utf8=New-Object Text.UTF8Encoding($false,$true);try{return $utf8.GetString($bytes)}catch{throw 'Decoded bytes are not valid UTF-8.'}
}
Export-ModuleMember -Function New-GfxBpeTokenizer,Get-GfxBpeTokenIds,ConvertFrom-GfxBpeTokenIds,ConvertTo-GfxByteAlphabet,ConvertFrom-GfxByteAlphabet
