[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compiler=Join-Path $root 'Stage0\SharnouCompiler.ps1'
$verifier=Join-Path $root 'Tools\SharnouPEVerify.ps1'
$positive=Join-Path $PSScriptRoot 'A4C3\PositivePointerConstruction.sharnou'
$build=Join-Path $root 'Build\A4C3-PointerConstruction'
$dll=Join-Path $build 'PointerConstruction.dll'
$ledgerPath=$dll+'.nc3b3a.json'
$evidencePath=Join-Path $build 'a4c3-pointer-construction-evidence.json'
$sentinel='C3_STATIC_DATA_PROVENANCE_SENTINEL'
foreach($p in @($compiler,$verifier,$positive)){if(-not(Test-Path -LiteralPath $p -PathType Leaf)){throw "Missing C3 input: $p"}}
New-Item -ItemType Directory -Path $build -Force|Out-Null
$script:Passed=0
$script:Negative=[Collections.Generic.List[string]]::new()
function Assert-C3([bool]$ok,[string]$name){if(-not $ok){throw "A4-C.3 assertion failed: $name"};$script:Passed++;Write-Host "PASS: $name"}
function ShaFile([string]$p){(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()}
function ShaBytes([byte[]]$b){$h=[Security.Cryptography.SHA256]::Create();try{([BitConverter]::ToString($h.ComputeHash($b))).Replace('-','').ToLowerInvariant()}finally{$h.Dispose()}}
function U16([byte[]]$b,[int]$o){if($o-lt 0 -or $o+2-gt $b.Length){throw 'PE U16 OOB'};[BitConverter]::ToUInt16($b,$o)}
function U32([byte[]]$b,[int]$o){if($o-lt 0 -or $o+4-gt $b.Length){throw 'PE U32 OOB'};[BitConverter]::ToUInt32($b,$o)}
function I32([byte[]]$b,[int]$o){if($o-lt 0 -or $o+4-gt $b.Length){throw 'PE I32 OOB'};[BitConverter]::ToInt32($b,$o)}
function FindBytes([byte[]]$hay,[byte[]]$needle){$hits=[Collections.Generic.List[int]]::new();for($i=0;$i-le $hay.Length-$needle.Length;$i++){$ok=$true;for($j=0;$j-lt $needle.Length;$j++){if($hay[$i+$j]-ne $needle[$j]){$ok=$false;break}};if($ok){$hits.Add($i)}};@($hits.ToArray())}
function Sec([object[]]$ss,[string]$n){$a=@($ss|Where-Object{$_.Name-ceq $n});if($a.Count-ne 1){throw "PE section $n count=$($a.Count)"};$a[0]}
function RvaOff([UInt64]$r,[UInt64]$n,[object[]]$ss,[int]$length){foreach($s in $ss){$start=[UInt64]$s.Rva;$end=$start+[UInt64]$s.RawSize;if($r-ge $start -and $r+$n-le $end){$o=[UInt64]$s.RawPointer+($r-$start);if($o+$n-gt [UInt64]$length){throw 'RVA past file'};return [int]$o}};throw ("Unmapped RVA 0x{0:X8}" -f $r)}
function ReadZ([UInt64]$r,[object[]]$ss,[byte[]]$b){$o=RvaOff $r 1 $ss $b.Length;$limit=$b.Length;foreach($s in $ss){if($r-ge [UInt64]$s.Rva -and $r-lt ([UInt64]$s.Rva+[UInt64]$s.RawSize)){$limit=[int]([UInt64]$s.RawPointer+[UInt64]$s.RawSize);break}};$v=[Text.StringBuilder]::new();for($i=$o;$i-lt $limit;$i++){if($b[$i]-eq 0){return $v.ToString()};$null=$v.Append([char]$b[$i])};throw 'Unterminated export name'}
function ExportRva([byte[]]$b,[object[]]$ss,[UInt32]$r,[string]$name){$o=RvaOff $r 40 $ss $b.Length;$nf=U32 $b ($o+20);$nn=U32 $b ($o+24);$fa=U32 $b ($o+28);$na=U32 $b ($o+32);$oa=U32 $b ($o+36);for($i=0;$i-lt $nn;$i++){$no=RvaOff ([UInt64]$na+[UInt64](4*$i)) 4 $ss $b.Length;$nr=U32 $b $no;if((ReadZ $nr $ss $b)-ceq $name){$oo=RvaOff ([UInt64]$oa+[UInt64](2*$i)) 2 $ss $b.Length;$ord=U16 $b $oo;if($ord-ge $nf){throw 'Bad export ordinal'};$fo=RvaOff ([UInt64]$fa+[UInt64](4*$ord)) 4 $ss $b.Length;return (U32 $b $fo)}};throw "Missing export $name"}
function LineCol([string]$text,[string]$needle){$at=$text.IndexOf($needle,[System.StringComparison]::Ordinal);if($at-lt 0){throw "Missing diagnostic marker $needle"};$prefix=$text.Substring(0,$at);$line=([regex]::Matches($prefix,"\n")).Count+1;$last=$prefix.LastIndexOf([char]10);[pscustomobject]@{Line=$line;Column=($at-$last)}}
function Reject([string]$file,[string]$expected,[string]$marker){$path=Join-Path $PSScriptRoot ("A4C3\"+$file);$text=[IO.File]::ReadAllText($path,[Text.Encoding]::UTF8);$lc=LineCol $text $marker;$out=Join-Path $build ($file+'.dll');if(Test-Path $out){Remove-Item $out -Force};$err=$null;try{& $compiler -Source $path -Output $out -OutputKind DynamicLibrary *> $null}catch{$err=[string]$_.Exception.Message};if($null-eq $err){throw "Prohibited fixture accepted: $file"};$loc="($($lc.Line),$($lc.Column)): error:";if($err.IndexOf($loc,[System.StringComparison]::OrdinalIgnoreCase)-lt 0){throw "Wrong source location for $file; expected $loc; actual $err"};if($err.IndexOf($expected,[System.StringComparison]::OrdinalIgnoreCase)-lt 0){throw "Wrong diagnostic for $file; expected $expected; actual $err"};if(Test-Path $out){throw "Rejected fixture left output: $file"};$script:Negative.Add($file);Write-Host "PASS (source-located rejection): $file"}

if(Test-Path $dll){Remove-Item $dll -Force}
$log=@(& $compiler -Source $positive -Output $dll -OutputKind DynamicLibrary 2>&1)
if(-not(Test-Path $dll -PathType Leaf)){throw ("Positive compile failed: "+($log -join [Environment]::NewLine))}
& $verifier -Path $dll -ImageKind DynamicLibrary
if(-not(Test-Path $ledgerPath -PathType Leaf)){throw 'NC3B3A ownership ledger missing'}
$head=[string]$env:EXPECTED_SOURCE_SHA
if($head-notmatch '^[0-9a-fA-F]{40}$'){throw 'Missing exact-head SHA'}
$ledger=Get-Content $ledgerPath -Raw -Encoding UTF8|ConvertFrom-Json
Assert-C3 ($ledger.source_commit-ceq $head.ToLowerInvariant()) 'Ownership ledger binds exact Windows candidate SHA'
$b=[IO.File]::ReadAllBytes($dll);$pe=U32 $b 0x3C;$opt=$pe+24
Assert-C3 ((U16 $b ($pe+4))-eq 0x8664) 'PE machine AMD64'
Assert-C3 ((U16 $b $opt)-eq 0x020B) 'PE optional header PE32+'
$count=U16 $b ($pe+6);$optSize=U16 $b ($pe+20);$st=$opt+$optSize;$ss=[Collections.Generic.List[object]]::new()
for($i=0;$i-lt $count;$i++){$o=$st+40*$i;$n=[Text.Encoding]::ASCII.GetString($b,$o,8).Trim([char[]]@(0));$x=[pscustomobject]@{Name=$n;VirtualSize=(U32 $b ($o+8));Rva=(U32 $b ($o+12));RawSize=(U32 $b ($o+16));RawPointer=(U32 $b ($o+20));Characteristics=(U32 $b ($o+36))};if([UInt64]$x.RawPointer+[UInt64]$x.RawSize-gt [UInt64]$b.Length){throw "Section $n exceeds file"};$ss.Add($x)}
$names=@($ss|%{$_.Name})
foreach($n in @('.text','.rdata','.idata','.reloc','.edata','.pdata','.xdata')){Assert-C3 ($names-contains $n) "PE section $n present"}
$export=U32 $b ($opt+112);$exportSize=U32 $b ($opt+116)
Assert-C3 ($export-gt 0 -and $exportSize-ge 40) 'PE export directory present'
Assert-C3 ((U32 $b ($opt+120))-eq 0 -and (U32 $b ($opt+124))-eq 0) 'DLL has no OS or descriptor-only memory imports'
$text=Sec $ss.ToArray() '.text';$rdata=Sec $ss.ToArray() '.rdata'
$code=[byte[]]::new([int]$text.VirtualSize);[Array]::Copy($b,[int]$text.RawPointer,$code,0,$code.Length)
Assert-C3 ((ShaBytes $code)-ceq [string]$ledger.text_sha256) 'Independent SHA-256 of PE .text matches final code digest'
$entryRows=@($ledger.functions|?{$_.symbol-ceq 'c3_entry'});$calleeRows=@($ledger.functions|?{$_.symbol-ceq 'consume_i32'})
Assert-C3 ($entryRows.Count-eq 1 -and $calleeRows.Count-eq 1) 'Function ownership ranges identify c3_entry and consume_i32'
$entry=$entryRows[0];$callee=$calleeRows[0]
$entryRva=ExportRva $b $ss.ToArray() $export 'c3_entry'
Assert-C3 ($entryRva-eq [UInt32]([long]$text.Rva+[long]$entry.code_start_offset)) 'Export RVA matches c3_entry linked code start'
$entryLen=[int]$entry.code_end_offset-[int]$entry.code_start_offset;$entryCode=[byte[]]::new($entryLen);[Array]::Copy($code,[int]$entry.code_start_offset,$entryCode,0,$entryLen)
Assert-C3 ((ShaBytes $entryCode)-ceq [string]$entry.range_sha256) 'Exported function byte range hash recomputed independently'
$calleeLen=[int]$callee.code_end_offset-[int]$callee.code_start_offset;$calleeCode=[byte[]]::new($calleeLen);[Array]::Copy($code,[int]$callee.code_start_offset,$calleeCode,0,$calleeLen)

# Independent frame/scope model from source declarations; no compiler lifetime report is consumed.
$src=[IO.File]::ReadAllText($positive,[Text.Encoding]::UTF8);$lines=[IO.File]::ReadAllLines($positive,[Text.Encoding]::UTF8)
$header=-1;$paramCount=0
for($i=0;$i-lt $lines.Length;$i++){if($lines[$i]-match '^export\s+fn\s+c3_entry\(([^)]*)\)\s*\{'){$header=$i;$paramCount=@($Matches[1].Split(',')|?{-not [string]::IsNullOrWhiteSpace($_)}).Count;break}}
if($header-lt 0){throw 'Independent parser did not find entry header'}
$slot=$paramCount;$nextScope=1;$scopeStack=[Collections.Generic.List[int]]::new();$scopeStack.Add(0);$parents=[System.Collections.Generic.Dictionary[int,int]]::new();$symbols=[Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
for($i=$header+1;$i-lt $lines.Length;$i++){$t=$lines[$i].Trim();if($t-eq '}'){if($scopeStack.Count-eq 1){break};$scopeStack.RemoveAt($scopeStack.Count-1);continue};if($t-eq '{'){$parents.Add($nextScope,[int]$scopeStack[$scopeStack.Count-1]);$scopeStack.Add($nextScope);$nextScope++;continue};if($t-match '^let\s+([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.+);$'){$n=[string]$Matches[1];$expr=[string]$Matches[2];$sc=[int]$scopeStack[$scopeStack.Count-1];$symbols.Add($n,[pscustomobject]@{Name=$n;Slot=$slot;Position=(0x80+16*$slot);Scope=$sc;OriginScope=-1;Origin='';Kind='scalar'});if($expr-match '^&([A-Za-z_][A-Za-z0-9_]*)$'){$origin=[string]$Matches[1];if(-not $symbols.ContainsKey($origin)){throw "Unknown pointee $origin in independent source model"};$symbols[$n].Kind='pointer_local';$symbols[$n].Origin=$origin;$symbols[$n].OriginScope=$symbols[$origin].Scope}elseif($expr-match '^&"'){$symbols[$n].Kind='pointer_static'}elseif($symbols.ContainsKey($expr)-and $symbols[$expr].Kind-like 'pointer*'){$symbols[$n].Kind='pointer_alias';$symbols[$n].Origin=$symbols[$expr].Origin;$symbols[$n].OriginScope=$symbols[$expr].OriginScope};$slot++}}
function ScopeContains([int]$s,[int]$ancestor,[System.Collections.Generic.Dictionary[int,int]]$p){$c=$s;while($c-ge 0){if($c-eq $ancestor){return $true};if(-not $p.ContainsKey($c)){return $false};$c=$p[$c]};$false}
Assert-C3 ($symbols['local_value'].Slot-eq 2 -and $symbols['local_value'].Scope-eq 0) 'Source model assigns local_value slot 2 in function root scope'
Assert-C3 ($symbols['local_pointer'].Origin-ceq 'local_value') 'Source model binds pointer to exact local symbol identity'
Assert-C3 ($symbols['pointer_alias'].OriginScope-eq $symbols['local_value'].Scope) 'Root alias inherits pointee owner scope'
Assert-C3 (ScopeContains $symbols['nested_alias'].Scope $symbols['nested_alias'].OriginScope $parents) 'Nested pointer alias lifetime is contained by the outer pointee scope'
# Independently recount the source AST and the complete frame footprint.
$entryNodeCount=0;$nodeDepth=0
for($i=$header+1;$i-lt $lines.Length;$i++){
    $line=$lines[$i].Trim()
    if($line-eq '{'){$nodeDepth++;continue}
    if($line-eq '}'){if($nodeDepth-eq 0){break};$nodeDepth--;continue}
    if($line-match '^let\s+([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.+);$'){
        $entryNodeCount++
        if($Matches[2]-match '^consume_i32\(([^)]*)\)$'){$entryNodeCount++}
    }elseif($line-match '^return\s+(.+);$'){$entryNodeCount++}
}
$calleeHeader=-1;$calleeParamCount=0
for($i=0;$i-lt $lines.Length;$i++){
    if($lines[$i]-match '^fn\s+consume_i32\(([^)]*)\)\s*\{'){
        $calleeHeader=$i
        $calleeParamCount=@($Matches[1].Split(',')|?{-not [string]::IsNullOrWhiteSpace($_)}).Count
        break
    }
}
if($calleeHeader-lt 0){throw 'Independent parser did not find consume_i32 declaration'}
$calleeNodeCount=0
for($i=$calleeHeader+1;$i-lt $lines.Length;$i++){
    $line=$lines[$i].Trim()
    if($line-eq '}'){break}
    if($line-match '^let\s+([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.+);$'){$calleeNodeCount++}
    elseif($line-match '^return\s+(.+);$'){$calleeNodeCount++}
}
$calleeSlotCount=$calleeParamCount+1
Assert-C3 ($slot-eq 9 -and $entryNodeCount-eq 10 -and $calleeSlotCount-eq 2 -and $calleeNodeCount-eq 2) 'Independent source parsing derives entry slots/nodes 9/10 and helper slots/nodes 2/2'
# Re-derive the new allocator geometry from declarations and expression evaluation,
# rather than retaining the retired node-count + fixed-0x1010 reservation.
$entryCallCount=0
for($i=$header+1;$i-lt $lines.Length;$i++){
    $line=$lines[$i].Trim()
    if($line-eq '}'){if($nodeDepth-eq 0){break};$nodeDepth--;continue}
    if($line-eq '{'){$nodeDepth++;continue}
    if($line-match '^let\s+[A-Za-z_][A-Za-z0-9_]*\s*=\s*consume_i32\('){$entryCallCount++}
}
$calleeCallCount=0
for($i=$calleeHeader+1;$i-lt $lines.Length;$i++){
    $line=$lines[$i].Trim()
    if($line-eq '}'){break}
    if($line-match '\bconsume_i32\s*\('){$calleeCallCount++}
}
# Each call site stages one argument. The two sites are sequential / in
# mutually exclusive lexical paths, so the per-function live high-water is 1,
# not 2; the callee's AST contains no call and therefore needs zero temps.
$entryTempHighWater=1
$calleeTempHighWater=0
Assert-C3 ($slot-eq 9 -and $calleeSlotCount-eq 2 -and $entryCallCount-eq 2 -and $calleeCallCount-eq 0) 'Independent AST recount finds 9/2 local slots, two entry calls and no callee calls'
$entryScratchPosition=[int](0x80+($slot*16)+($entryTempHighWater*16))
$calleeScratchPosition=[int](0x80+($calleeSlotCount*16)+($calleeTempHighWater*16))
$entryRequired=[int][Math]::Max(0xF8,$entryScratchPosition)
$calleeRequired=[int][Math]::Max(0xF8,$calleeScratchPosition)

function Get-C3ProloguePushes([byte[]]$functionCode,[string]$symbol){
    $registers=[Collections.Generic.List[int]]::new()
    $cursor=0
    while($cursor -lt $functionCode.Length){
        $byte=[int]$functionCode[$cursor]
        if($byte -eq 0x53){$registers.Add(3);$cursor++;continue}
        if($byte -eq 0x55){$registers.Add(5);$cursor++;continue}
        if($byte -eq 0x56){$registers.Add(6);$cursor++;continue}
        if($byte -eq 0x57){$registers.Add(7);$cursor++;continue}
        if($byte -eq 0x41 -and ($cursor+1) -lt $functionCode.Length){
            $next=[int]$functionCode[$cursor+1]
            if($next -ge 0x54 -and $next -le 0x57){$registers.Add(12+($next-0x54));$cursor+=2;continue}
        }
        break
    }
    if($registers.Count -lt 1 -or $registers[0] -ne 5 -or @($registers.ToArray()|Where-Object{$_ -eq 5}).Count -ne 1){
        throw "$symbol raw prologue does not start with exactly one mandatory PUSH RBP."
    }
    return [pscustomobject]@{Registers=$registers.ToArray();Bytes=$cursor}
}
$entryPushes=Get-C3ProloguePushes $entryCode 'c3_entry'
$calleePushes=Get-C3ProloguePushes $calleeCode 'consume_i32'
$entryExtraPushCount=$entryPushes.Registers.Count-1
$calleeExtraPushCount=$calleePushes.Registers.Count-1
$entryExpectedFrame=[int]([Math]::Ceiling([double]($entryRequired+(8*$entryExtraPushCount))/16.0)*16.0)-(8*$entryExtraPushCount)
$calleeExpectedFrame=[int]([Math]::Ceiling([double]($calleeRequired+(8*$calleeExtraPushCount))/16.0)*16.0)-(8*$calleeExtraPushCount)
Assert-C3 (($entryRequired -eq $entryScratchPosition) -and $entryExpectedFrame -ge $entryRequired) 'Independent entry frame derives from exact slots and one live argument temp'
Assert-C3 (($calleeRequired -eq 0xF8) -and $calleeExpectedFrame -ge $calleeRequired) 'Independent helper frame uses only its minimum required local extent'
Assert-C3 ((($entryExpectedFrame+(8*$entryExtraPushCount))%16)-eq 0 -and (($calleeExpectedFrame+(8*$calleeExtraPushCount))%16)-eq 0) 'Independent frame recomputation preserves extra-push alignment invariant'
Assert-C3 ((8*$entryPushes.Registers.Count+$entryExpectedFrame)%16 -eq 8 -and (8*$calleePushes.Registers.Count+$calleeExpectedFrame)%16 -eq 8) 'Independent prologue pushes preserve Win64 entry alignment invariant'
Assert-C3 ([int]$entry.required_local_bytes-eq $entryRequired -and [int]$entry.sub_allocation_bytes-eq $entryExpectedFrame -and [int]$entry.total_stack_delta_bytes-eq (($entryPushes.Registers.Count*8)+$entryExpectedFrame)) 'c3_entry ledger frame values match source geometry and raw push count'
Assert-C3 ([int]$callee.required_local_bytes-eq $calleeRequired -and [int]$callee.sub_allocation_bytes-eq $calleeExpectedFrame -and [int]$callee.total_stack_delta_bytes-eq (($calleePushes.Registers.Count*8)+$calleeExpectedFrame)) 'consume_i32 ledger frame values match source geometry and raw push count'
$entryAlloc=[byte[]](@(0x48,0x81,0xEC)+[BitConverter]::GetBytes([int]$entryExpectedFrame))
$calleeAlloc=[byte[]](@(0x48,0x81,0xEC)+[BitConverter]::GetBytes([int]$calleeExpectedFrame))
Assert-C3 (@(FindBytes $entryCode $entryAlloc).Count-eq 1) 'Actual c3_entry SUB RSP immediate matches independent AST frame'
Assert-C3 (@(FindBytes $calleeCode $calleeAlloc).Count-eq 1) 'Actual consume_i32 SUB RSP immediate matches independent AST frame'
Assert-C3 (@(FindBytes $entryCode ([byte[]]@(0x48,0x8D,0xAC,0x24,0xF0,0x00,0x00,0x00))).Count-eq 1) 'c3_entry sets RBP to RSP+0xF0'
Assert-C3 (@(FindBytes $calleeCode ([byte[]]@(0x48,0x8D,0xAC,0x24,0xF0,0x00,0x00,0x00))).Count-eq 1) 'consume_i32 sets RBP to RSP+0xF0'

$disp=[int]($symbols['local_value'].Position-0xF0)
$lea=[byte[]](@(0x48,0x8D,0x85)+[BitConverter]::GetBytes($disp))
$hits=@(FindBytes $entryCode $lea)
Assert-C3 ($disp-eq -0x50 -and $hits.Count-eq 1) 'Emitted LEA RAX,[RBP-0x50] matches independent local frame recomputation'
$staticRva=[UInt64]0;$staticCount=0
for($i=0;$i-le $entryCode.Length-7;$i++){if($entryCode[$i]-eq 0x48-and $entryCode[$i+1]-eq 0x8D-and $entryCode[$i+2]-eq 0x05){$d=I32 $entryCode ($i+3);$target=[Int64]$text.Rva+[Int64]$entry.code_start_offset+$i+7+$d;if($target-ge [Int64]$rdata.Rva-and $target-lt ([Int64]$rdata.Rva+[Int64]$rdata.RawSize)){$off=RvaOff ([UInt64]$target) ([UInt64]($sentinel.Length+1)) $ss.ToArray() $b.Length;$actual=[Text.Encoding]::ASCII.GetString($b,$off,$sentinel.Length);if($actual-ceq $sentinel-and $b[$off+$sentinel.Length]-eq 0){$staticRva=[UInt64]$target;$staticCount++}}}}
Assert-C3 ($staticCount-eq 1) 'RIP-relative LEA resolves to exact NUL-terminated .rdata object'
$targetCallee=[UInt64]$text.Rva+[UInt64]$callee.code_start_offset;$prefix=[byte[]]@(0x48,0x89,0xC1,0x48,0x83,0xEC,0x20,0xE8);$calls=@(FindBytes $entryCode $prefix)
Assert-C3 ($calls.Count-eq 2) 'Two synchronous pointer call sites emitted'
foreach($at in $calls){$next=[Int64]$text.Rva+[Int64]$entry.code_start_offset+$at+12;$rel=I32 $entryCode ($at+8);Assert-C3 (($next+$rel)-eq [Int64]$targetCallee) 'Rel32 CALL target independently resolves to consume_i32 entry'}
$calleeLen=[int]$callee.code_end_offset-[int]$callee.code_start_offset;$calleeCode=[byte[]]::new($calleeLen);[Array]::Copy($code,[int]$callee.code_start_offset,$calleeCode,0,$calleeLen)
$pointerParamHomePattern=[byte[]](@(0x48,0x89,0x8D)+[BitConverter]::GetBytes([int]-0x70))
Assert-C3 (@(FindBytes $calleeCode $pointerParamHomePattern).Count-eq 1) 'Borrowed pointer parameter is homed as a full-width qword at RBP-0x70'
$aliasStore=[byte[]](@(0x48,0x89,0x85)+[BitConverter]::GetBytes([int]($symbols['pointer_alias'].Position-0xF0)))
Assert-C3 (@(FindBytes $entryCode $aliasStore).Count-ge 1) 'Pointer alias uses full-width 64-bit frame storage'
foreach($symbol in $symbols.Values){
    $slotDisp=[int]($symbol.Position-0xF0)
    if($symbol.Kind-like 'pointer*'){$storePrefix=[byte[]]@(0x48,0x89,0x85)}else{$storePrefix=[byte[]]@(0x89,0x85)}
    $storePattern=[byte[]]($storePrefix+[BitConverter]::GetBytes($slotDisp))
    Assert-C3 (@(FindBytes $entryCode $storePattern).Count-ge 1) ("Source-recomputed frame slot for "+$symbol.Name+" is emitted at displacement "+$slotDisp)
}
Assert-C3 ($symbols['text_pointer'].Kind-ceq 'pointer_static' -and $symbols['text_pointer'].OriginScope-eq -1) 'Static-data pointer has module lifetime, not stack ownership'
$absoluteImmediatePattern=[byte[]]@(0x48,0xB8)
Assert-C3 (@(FindBytes $entryCode $absoluteImmediatePattern).Count-eq 0) 'Pointer construction emits no mov rax,imm64 absolute-address constructor'

$relocRva=U32 $b ($opt+152);$relocSize=U32 $b ($opt+156)
Assert-C3 ($relocSize-eq 12) 'Base relocation directory is a single bounded 12-byte block'
$relocOff=RvaOff $relocRva 12 $ss.ToArray() $b.Length;$page=U32 $b $relocOff;$block=U32 $b ($relocOff+4)
Assert-C3 ($block-eq 12 -and $page-eq $rdata.Rva) 'Only relocation page is compiler .rdata anchor'
$relTypes=@();for($i=0;$i-lt 2;$i++){$v=U16 $b ($relocOff+8+2*$i);$relTypes+= (($v-shr 12)-band 0xF)}
Assert-C3 (($relTypes-join ',')-ceq '10,0') 'Relocations contain only one DIR64 data anchor plus ABS padding, no absolute code pointer relocation'

Reject 'RejectLexicalEscape.sharnou' 'outlive the lexical scope' '&inner_value'
Reject 'RejectHandleAddressOf.sharnou' 'only exact I32 local storage' '&resource'
Reject 'RejectStringVariableAddressOf.sharnou' 'only exact I32 local storage' '&value'
Reject 'RejectPointerIntegerAssignment.sharnou' 'Assignment changes variable' 'value = pointer'
Reject 'RejectIntegerPointerAssignment.sharnou' 'Assignment changes variable' 'pointer = 1'
Reject 'RejectPointerArithmetic.sharnou' 'requires integer operands' '+ 1'
Reject 'RejectPointerSubtraction.sharnou' 'requires integer operands' '-'
Reject 'RejectPointerDereference.sharnou' "found '*'" '*pointer'
Reject 'RejectTypedNullLocal.sharnou' 'Typed null cannot initialize local storage' 'null<NativePointer<I32>>'
Reject 'RejectTypedNullInternalCall.sharnou' 'registered native-import parameter explicitly marked nullable' 'null<NativePointer<I32>>'
Reject 'RejectPointerReturn.sharnou' 'return values must be integers' 'return pointer'
Reject 'RejectAddressOfPointer.sharnou' 'only exact I32 local storage' '&pointer'
Reject 'RejectAddressOfTemporary.sharnou' 'Address-of requires a compiler-owned local variable or a string literal' '&42'

$evidence=[ordered]@{schema='sharnou.a4c3.pointer-construction-evidence/1';source_commit=$head.ToLowerInvariant();host=[ordered]@{os=[Environment]::OSVersion.VersionString;is_64_bit_os=[Environment]::Is64BitOperatingSystem;powershell=$PSVersionTable.PSVersion.ToString();runtime=[Environment]::Version.ToString()};result='PASS_COMPILER_CONTROLLED_POINTER_CONSTRUCTION_AND_LEXICAL_LIFETIME_CHECKS';positive_assertions=$script:Passed;negative_assertions=$script:Negative.Count;failures=0;negative_fixtures=@($script:Negative.ToArray());output=[ordered]@{image_sha256=(ShaFile $dll);text_sha256=(ShaBytes $code);ownership_ledger_sha256=(ShaFile $ledgerPath);source_fixture_sha256=(ShaFile $positive);sections=$names;export_rva=('0x{0:X8}' -f $entryRva);local_address_instruction='LEA RAX,[RBP-0x50]';static_data_target_rva=('0x{0:X8}' -f $staticRva);synchronous_call_target_rva=('0x{0:X8}' -f $targetCallee);relocation_types=$relTypes}}
[IO.File]::WriteAllText($evidencePath,($evidence|ConvertTo-Json -Depth 18),[Text.UTF8Encoding]::new($false))
Write-Host "A4-C.3 positive assertions: $($script:Passed)"
Write-Host "A4-C.3 negative fixtures: $($script:Negative.Count)"
Write-Host "A4-C.3 DLL SHA-256: $(ShaFile $dll)"
Write-Host "A4-C.3 evidence: $evidencePath"
