[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$evidence=Join-Path $root 'Build\CompilerSkills'
$boot=Join-Path $root 'Build\Stage8C2Evidence'
$manifest=Join-Path $boot 'stage8c2-selfhost-bootstrap-evidence.json'
$verifier=Join-Path $root 'Tools\SharnouPEVerify.ps1'
$pwshCommand=Get-Command pwsh -ErrorAction SilentlyContinue
if($null -eq $pwshCommand){throw 'PowerShell 7 (pwsh) is required to execute compiler engineering skill subtests.'}
$pwsh=$pwshCommand.Source
$utf8=[Text.UTF8Encoding]::new($false,$true)
$script:Passed=0;$script:Failed=0;$script:Records=[Collections.Generic.List[object]]::new()
function Record([string]$Name,[bool]$Pass,[string]$Detail){
 $script:Records.Add([pscustomobject]@{Skill=$Name;Result=$(if($Pass){'PASS'}else{'FAIL'});Detail=$Detail})|Out-Null
 if($Pass){$script:Passed++;Write-Host "PASS [$Name] $Detail" -ForegroundColor Green}else{$script:Failed++;Write-Host "FAIL [$Name] $Detail" -ForegroundColor Red}
}
function HashFile([string]$Path){(Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()}
function Q([string]$s){
 if($null -eq $s){$s=''};if($s.Length -gt 0 -and $s -notmatch '[\s"]'){return $s}
 $b=[Text.StringBuilder]::new();[void]$b.Append('"');$n=0
 foreach($c in $s.ToCharArray()){
  if($c -eq '\'){$n++;continue}
  if($c -eq '"'){for($i=0;$i -lt 2*$n+1;$i++){[void]$b.Append('\')};[void]$b.Append('"');$n=0;continue}
  for($i=0;$i -lt $n;$i++){[void]$b.Append('\')};$n=0;[void]$b.Append($c)
 }
 for($i=0;$i -lt 2*$n;$i++){[void]$b.Append('\')};[void]$b.Append('"');$b.ToString()
}
function Run([string]$Exe,[string[]]$ArgumentVector=@(),[int]$Limit=300000){
 # ArgumentList keeps each argv token distinct and delegates Windows quoting to
 # ProcessStartInfo. Avoid the automatic PowerShell $Args variable name.
 $pi=[Diagnostics.ProcessStartInfo]::new();$pi.FileName=$Exe
 foreach($argument in $ArgumentVector){$pi.ArgumentList.Add([string]$argument)}
 $pi.WorkingDirectory=$root;$pi.UseShellExecute=$false;$pi.CreateNoWindow=$true;$pi.RedirectStandardOutput=$true;$pi.RedirectStandardError=$true
 $p=[Diagnostics.Process]::new();$p.StartInfo=$pi;$sw=[Diagnostics.Stopwatch]::StartNew()
 try{
  if(-not $p.Start()){throw "Could not start $Exe"}
  $o=$p.StandardOutput.ReadToEndAsync();$e=$p.StandardError.ReadToEndAsync();$to=-not $p.WaitForExit($Limit)
  if($to){try{$p.Kill($true)}catch{try{$p.Kill()}catch{}};if(-not $p.WaitForExit(5000)){throw 'Timed-out process did not terminate.'}}
  $sw.Stop();[pscustomobject]@{Exit=$(if($to){-2}else{$p.ExitCode});Timeout=$to;Out=$o.GetAwaiter().GetResult();Err=$e.GetAwaiter().GetResult();Ms=[Math]::Round($sw.Elapsed.TotalMilliseconds,3)}
 }finally{$p.Dispose()}
}
function U16([byte[]]$b,[int]$o){if($o -lt 0 -or $o+2 -gt $b.Length){throw 'PE U16 out of range'};[BitConverter]::ToUInt16($b,$o)}
function U32([byte[]]$b,[int]$o){if($o -lt 0 -or $o+4 -gt $b.Length){throw 'PE U32 out of range'};[BitConverter]::ToUInt32($b,$o)}
function PeAudit([string]$path){
 $b=[IO.File]::ReadAllBytes($path)
 if($b.Length -lt 512 -or $b[0] -ne 77 -or $b[1] -ne 90){throw 'Invalid DOS header'}
 $pe=[int](U32 $b 60);if($pe -lt 64 -or $pe+24 -gt $b.Length -or (U32 $b $pe) -ne 0x4550){throw 'Invalid PE signature'}
 $coff=$pe+4;$machine=U16 $b $coff;$count=U16 $b ($coff+2);$stamp=U32 $b ($coff+4);$optSize=U16 $b ($coff+16);$o=$coff+20
 if($o+$optSize -gt $b.Length -or $optSize -lt 240){throw 'Truncated optional header'}
 $magic=U16 $b $o;$entry=U32 $b ($o+16);$sa=U32 $b ($o+32);$fa=U32 $b ($o+36);$dll=U16 $b ($o+70)
 $import=U32 $b ($o+120);$exception=U32 $b ($o+136);$reloc=U32 $b ($o+152);$sizeImage=U32 $b ($o+56)
 if($machine -ne 0x8664 -or $count -ne 6 -or $stamp -ne 0 -or $magic -ne 0x20b -or $dll -ne 0x8140 -or $sa -ne 0x1000 -or $fa -ne 0x200 -or !$entry -or !$import -or !$exception -or !$reloc){throw 'PE architecture/header/alignment/directory mismatch'}
 $table=$o+$optSize;if($table+$count*40 -gt $b.Length){throw 'Section table exceeds file bounds'};$names=@();$text=$false
 for($i=0;$i -lt $count;$i++){
  $s=$table+$i*40;$name=[Text.Encoding]::ASCII.GetString($b,$s,8).Trim([char]0);$vs=U32 $b ($s+8);$va=U32 $b ($s+12);$rs=U32 $b ($s+16);$rp=U32 $b ($s+20)
  if(($va%0x1000)-ne 0 -or [UInt64]$va+[UInt64][Math]::Max($vs,$rs) -gt $sizeImage -or ($rs -gt 0 -and (($rp%0x200)-ne 0 -or [UInt64]$rp+[UInt64]$rs -gt $b.Length))){throw "Section $name range/alignment invalid"}
  if($name -eq '.text' -and $entry -ge $va -and [UInt64]$entry -lt ([UInt64]$va+[UInt64][Math]::Max($vs,$rs))){$text=$true};$names+= $name
 }
 if(($names -join ',') -cne '.text,.rdata,.idata,.reloc,.pdata,.xdata' -or !$text){throw 'Section order or entry point invalid'}
 [pscustomobject]@{Path=$path;Bytes=$b.Length;SHA256=(HashFile $path);Sections=$names;StackReserve=[BitConverter]::ToUInt64($b,$o+72);StackCommit=[BitConverter]::ToUInt64($b,$o+80)}
}
New-Item -ItemType Directory -Path $evidence -Force|Out-Null
if(!(Test-Path $pwsh)){throw 'PowerShell 7 child host is unavailable'}
# 1. ABI frame and unwind guard.
try{
 foreach($test in @('Test-Win64AbiPlanner.ps1','Test-RbxAbiPreservation.ps1','Test-StackProbe.ps1')){
  $path=Join-Path $root ('Tests\'+$test);if(!(Test-Path $path)){throw "Missing $test"}
  $r=Run $pwsh @('-NoProfile','-NonInteractive','-File',$path) 600000
  if($r.Timeout -or $r.Exit -ne 0){throw "$test exit=$($r.Exit); stdout=$($r.Out); stderr=$($r.Err)"}
 }
 $abi=Get-Content (Join-Path $root 'Tools\SharnouWin64Abi.psm1') -Raw
 if($abi -notmatch 'TotalStackDeltaBytes'){throw 'ABI planner lacks TotalStackDeltaBytes'}
 $pe=PeAudit (Join-Path $boot 'Stage3Compiler.exe')
 if($pe.StackReserve -lt 1048576 -or $pe.StackCommit -lt 4096 -or $pe.StackCommit -gt $pe.StackReserve){throw 'PE stack reserve/commit out of range'}
 Record 'abi-frame-guard' $true "planner/RBX/stack-probe suites pass; reserve/commit=$($pe.StackReserve)/$($pe.StackCommit)"
}catch{Record 'abi-frame-guard' $false $_.Exception.Message}
# 2. Independent PE header audit plus repository PE verifier.
try{
 foreach($n in @('Stage1Compiler.exe','Stage2Compiler.exe','Stage3Compiler.exe')){
  $path=Join-Path $boot $n;if(!(Test-Path $path)){throw "Missing $n"}
  $null=PeAudit $path;$v=Run $pwsh @('-NoProfile','-NonInteractive','-File',$verifier,'-Path',$path) 90000
  if($v.Timeout -or $v.Exit -ne 0){throw "PE verifier rejected $n; $($v.Out); $($v.Err)"}
 }
 Record 'pe-header-audit' $true 'Stage1/Stage2/Stage3 parsed independently and accepted by SharnouPEVerify'
}catch{Record 'pe-header-audit' $false $_.Exception.Message}
# 3. Eleven-module Stage0 self-host fixed-point proof.
try{
 if(!(Test-Path $manifest)){throw 'Missing Stage8C2 manifest'};$m=Get-Content $manifest -Raw|ConvertFrom-Json
 if($m.Result -cne 'PASS' -or $m.Failed -ne 0 -or $m.Bootstrap.SourceBundle.ModuleCount -ne 11){throw 'Eleven-module bootstrap manifest is not PASS'}
 $p2=Join-Path $boot 'Stage2Compiler.exe';$p3=Join-Path $boot 'Stage3Compiler.exe';$h2=HashFile $p2;$h3=HashFile $p3
 if($h2 -cne $h3 -or !$m.Bootstrap.FixedPointSHA256Equal -or ([string]$m.Bootstrap.Stage2SHA256) -ine $h2 -or ([string]$m.Bootstrap.Stage3SHA256) -ine $h3){throw "Hash mismatch/stale manifest $h2 / $h3"}
 $b2=[IO.File]::ReadAllBytes($p2);$b3=[IO.File]::ReadAllBytes($p3)
 if($b2.Length -ne $b3.Length -or -not [Linq.Enumerable]::SequenceEqual([byte[]]$b2,[byte[]]$b3)){throw 'Raw Stage2/Stage3 bytes differ'}
 # Native Stage1 pass order is a hard contract: lexer -> parser -> Sema/ownership
 # -> typed-IR lowering -> Verify-TypedIR -> codegen -> PE/JIT linker.
 $stage1=Get-Content (Join-Path $root 'Compiler\SharnouStage1.sharnou') -Raw
 $stage1Passes=@('Stage8LexerTokenize(','Stage8ParserParse(','Stage8BSemaCheck(','Stage8BFullLowerProgramToWorkspace(','Stage9AVerifyTypedIR(','Stage8CCodeGenX64(','Stage8CPeLinkAndWrite(')
 $lastPass=-1
 foreach($pass in $stage1Passes){$at=$stage1.IndexOf($pass,[StringComparison]::Ordinal);if($at -le $lastPass){throw "Stage1 pass boundary/order violation at $pass"};$lastPass=$at}
 $stage0Source=Get-Content (Join-Path $root 'Stage0\SharnouCompiler.ps1') -Raw
 $stage0Passes=@('Initialize-Tokens -Text $sourceText','Parse-Module -Module $module','$script:SharnouIR=ConvertTo-SharnouIR','$null=Verify-SharnouIR -Module $script:SharnouIR','$null=Verify-TypedIR -Module $script:SharnouIR','$resolvedImportSets = Resolve-ModuleImports','Emit-PeUnwindInfo -Context $runtimeFunction.Context','Emit-PeImportTable -Idata $idata')
 $lastPass=-1
 foreach($pass in $stage0Passes){$at=$stage0Source.LastIndexOf($pass,[StringComparison]::Ordinal);if($at -le $lastPass){throw "Stage0 pass boundary/order violation at $pass"};$lastPass=$at}
 # Compiler passes are headless. Import-table strings for generated game
 # executables are permitted; actual GUI calls or editor/view state are not.
 $passFiles=@('Compiler\Token.sharnou','Compiler\Lexer.sharnou','Compiler\Ast.sharnou','Compiler\Parser.sharnou','Compiler\Sema.sharnou','Compiler\IrBuilderFull.sharnou','Compiler\IrVerifierFull.sharnou','Compiler\CodeGenX64.sharnou','Compiler\PeLinker.sharnou','Compiler\JitRuntime.sharnou','Compiler\SharnouStage1.sharnou')
 $uiCall='(?im)\b(CreateWindowExA|ShowWindow|UpdateWindow|PeekMessageA|TranslateMessage|DispatchMessageA|DestroyWindow|IsWindow|D3D11CreateDeviceAndSwapChain|CreateDXGIFactory)\s*\('
 $editorState='(?i)\b(EditorState|ActiveDocument|SelectedPanel|ViewportState|DockingLayout|ImGuiContext|ImGui::)'
 foreach($relative in $passFiles){$passText=Get-Content (Join-Path $root $relative) -Raw;if($passText -match $uiCall){throw "GUI/windowing call leaked into compiler pass: $relative"};if($passText -match $editorState){throw "Editor/UI state leaked into compiler pass: $relative"}}
 if($stage0Source -match $editorState){throw 'Editor/UI state leaked into Stage0 compiler host'}
 Record 'stage0-selfhost-gate' $true "11-module exact byte/hash fixed point; Stage1/Stage0 pass order and headless compiler-pass boundaries verified: $h2"
}catch{Record 'stage0-selfhost-gate' $false $_.Exception.Message}
# 4. Minimal reproducer, fault classification, scoped patch, and test lock.
try{
 $registry=Get-Content (Join-Path $root 'Tests\Regression\index.json') -Raw|ConvertFrom-Json
 if($registry.schema -cne 'Sharnou.CompilerRegressionRegistry.v1' -or !$registry.cases.Count){throw 'Regression registry invalid'}
 $stage1=Get-Content (Join-Path $root 'Compiler\SharnouStage1.sharnou') -Raw;$verifyAt=$stage1.IndexOf('Stage9AVerifyTypedIR(');$codegenAt=$stage1.IndexOf('Stage8CCodeGenX64(')
 if($verifyAt -lt 0 -or $codegenAt -le $verifyAt){throw 'TypedIR must be verified before code generation'}
 foreach($case in $registry.cases){
  if(!$case.failureClass -or !$case.scopedPatch.Count){throw "Regression $($case.id) lacks classification/scoped patch"}
  $fixture=Join-Path $root $case.minimalReproducer;$test=Join-Path $root $case.lockedTest
  if(!(Test-Path $fixture) -or !(Test-Path $test)){throw "Fixture/test missing for $($case.id)"}
  foreach($p in $case.scopedPatch){if(!(Test-Path (Join-Path $root $p))){throw "Patch path missing: $p"}}
  $fc=[regex]::Matches((Get-Content $fixture -Raw),'(?m)^fn reg_fn_\d+\(').Count
  if($fc -ne $case.declaredFunctionCount){throw "Fixture count mismatch: $fc"}
  $tt=Get-Content $test -Raw
  if($tt -notmatch 'function-offset-capacity\.sharnou' -or $tt -notmatch '257-function'){throw 'Owning suite does not lock the reproducer'}
 }
 $cg=Get-Content (Join-Path $root 'Compiler\CodeGenX64.sharnou') -Raw
 $jit=Get-Content (Join-Path $root 'Compiler\JitRuntime.sharnou') -Raw
 if($stage1 -notmatch 'workspaceStorage: Int64\[\]=new Int64\[3875648\]' -or
    $stage1 -notmatch 'functionOffsetsStorage: Int64\[\]=new Int64\[768\]' -or
    $cg -notmatch 'len\(functionOffsets\)<768' -or
    $cg -notmatch 'functionCount\*2>len\(functionOffsets\)' -or
    $cg -notmatch 'functionCount>384' -or
    $jit -notmatch 'len\(workspace\)<3875648' -or
    $jit -notmatch 'len\(functionOffsets\)<768' -or
    $jit -notmatch 'runtimeCount>384'){throw '384-function workspace/offset guard was removed or is inconsistent'}
 Record 'ir-codegen-regression' $true "$($registry.cases.Count) classified/scoped regression fixture(s) locked; verifier precedes codegen"
}catch{Record 'ir-codegen-regression' $false $_.Exception.Message}
# 5. Compile latency, PE size/determinism, hot-loop output/runtime and readability.
try{
 $p2=Join-Path $boot 'Stage2Compiler.exe';$p3=Join-Path $boot 'Stage3Compiler.exe'
 if((HashFile $p2) -cne (HashFile $p3)){throw 'Fixed point required before performance comparison'}
 $src=Join-Path $root 'Tests\Benchmarks\compiler-hot-loop.sharnou';$raw=[IO.File]::ReadAllBytes($src)
 if($raw.Length -ge 3 -and $raw[0] -eq 239 -and $raw[1] -eq 187 -and $raw[2] -eq 191){throw 'Benchmark fixture has BOM'}
 $source=Get-Content $src -Raw
 foreach($line in ($source -split '\r?\n')){if($line.Length -gt 120 -or $line.Contains([char]9) -or $line -match '[ \t]+$'){throw 'Benchmark readability policy failed'}}
 $dir=Join-Path $evidence 'perf';New-Item -ItemType Directory -Path $dir -Force|Out-Null
 $baseMs=[Collections.Generic.List[double]]::new();$candMs=[Collections.Generic.List[double]]::new()
 $pairList=@(
  [pscustomobject]@{Exe=$p2;Out=(Join-Path $dir 'hotloop-stage2.exe');Times=$baseMs},
  [pscustomobject]@{Exe=$p3;Out=(Join-Path $dir 'hotloop-stage3.exe');Times=$candMs}
 )
 foreach($item in $pairList){
  for($i=0;$i -lt 3;$i++){
   $r=Run -Exe $item.Exe -ArgumentVector ([string[]]@('--emit-mode=aot',$src,$item.Out)) -Limit 180000
   if($r.Timeout -or $r.Exit -ne 0 -or $r.Err.Length -gt 0){throw "Compile sample failed: exe=$($item.Exe); arguments=[$($ArgumentVector -join ' | ')]; output=$($item.Out); timeout=$($r.Timeout); exit=$($r.Exit); stdout=[$($r.Out)]; stderr=[$($r.Err)]"}
   $item.Times.Add($r.Ms)|Out-Null
  }
  $v=Run $pwsh @('-NoProfile','-NonInteractive','-File',$verifier,'-Path',$item.Out) 60000
  if($v.Exit -ne 0){throw 'Benchmark PE rejected'}
 }
 $bexe=Join-Path $dir 'hotloop-stage2.exe';$cexe=Join-Path $dir 'hotloop-stage3.exe'
 $bh=HashFile $bexe;$ch=HashFile $cexe;$bs=(Get-Item $bexe).Length;$cs=(Get-Item $cexe).Length
 if($bh -cne $ch -or $cs -gt $bs){throw 'Candidate code-size/output determinism regression'}
 $bout=$null;$cout=$null;$br=[Collections.Generic.List[double]]::new();$cr=[Collections.Generic.List[double]]::new()
 for($i=0;$i -lt 5;$i++){
  $r=Run $bexe @() 60000;if($r.Exit -ne 0 -or $r.Err.Length){throw 'Baseline hot-loop failed'}
  if($null -eq $bout){$bout=$r.Out}elseif($bout -cne $r.Out){throw 'Baseline output varies'};$br.Add($r.Ms)|Out-Null
  $r=Run $cexe @() 60000;if($r.Exit -ne 0 -or $r.Err.Length){throw 'Candidate hot-loop failed'}
  if($null -eq $cout){$cout=$r.Out}elseif($cout -cne $r.Out){throw 'Candidate output varies'};$cr.Add($r.Ms)|Out-Null
 }
 if($bout.Trim() -cne '4999950000' -or $cout -cne $bout){throw "Hot-loop output mismatch: $bout / $cout"}
 $bsamples=[double[]]$baseMs.ToArray();$csamples=[double[]]$candMs.ToArray();$brun=[double[]]$br.ToArray();$crun=[double[]]$cr.ToArray()
 $bcm=($bsamples|Sort-Object)[1];$ccm=($csamples|Sort-Object)[1];$bm=($brun|Sort-Object)[2];$cm=($crun|Sort-Object)[2]
 $cb=[Math]::Max(2.5*$bcm,$bcm+25);$rb=[Math]::Max(2.5*$bm,$bm+25)
 if($ccm -gt $cb -or $cm -gt $rb){throw 'Compile/runtime budget exceeded'}
 $perf=[ordered]@{Schema='Sharnou.CompilerSkills.Performance.v1';Baseline='Stage2Compiler.exe';Candidate='Stage3Compiler.exe';SourceSHA256=(HashFile $src);Compile=@{BaselineMs=$bsamples;CandidateMs=$csamples;BaselineMedianMs=$bcm;CandidateMedianMs=$ccm;BudgetMs=$cb};Image=@{BaselineSHA256=$bh;CandidateSHA256=$ch;BaselineBytes=$bs;CandidateBytes=$cs};Runtime=@{BaselineMs=$brun;CandidateMs=$crun;BaselineMedianMs=$bm;CandidateMedianMs=$cm;BudgetMs=$rb};Output=@{Expected='4999950000';Baseline=$bout;Candidate=$cout};Readability=@{MaxLineLength=120;Utf8NoBom=$true;NoTabsOrTrailingWhitespace=$true};Result='PASS'}
 [IO.File]::WriteAllText((Join-Path $evidence 'perf-baseline-vs-candidate.json'),($perf|ConvertTo-Json -Depth 12),[Text.UTF8Encoding]::new($false))
 Record 'perf-budget-triage' $true "compile medians=$bcm/$ccm ms; output PE bytes=$cs; hot-loop medians=$bm/$cm ms; output=$($bout.Trim())"
}catch{Record 'perf-budget-triage' $false $_.Exception.Message}
$summary=[ordered]@{Schema='Sharnou.CompilerSkills.Evidence.v1';Result=$(if($script:Passed -eq 5 -and $script:Failed -eq 0){'PASS'}else{'FAIL'});Passed=$script:Passed;Failed=$script:Failed;Total=5;Head=(git -C $root rev-parse HEAD 2>$null);Skills=$script:Records.ToArray()}
$path=Join-Path $evidence 'compiler-skills-evidence.json';[IO.File]::WriteAllText($path,($summary|ConvertTo-Json -Depth 16),[Text.UTF8Encoding]::new($false))
Write-Host "Compiler engineering skills: $($script:Passed)/5 PASS; $($script:Failed) FAIL"
Write-Host "Evidence: $path"
if($script:Passed -ne 5 -or $script:Failed -ne 0){throw 'Compiler engineering skills did not pass 5/5.'}
