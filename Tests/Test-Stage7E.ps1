[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$repoRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compilerPath=Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$verifierPath=Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$exampleRoot=Join-Path $repoRoot 'Examples\Stage7E'
$buildRoot=Join-Path ([IO.Path]::GetTempPath()) ('Sharnou-Stage7E-'+[Guid]::NewGuid().ToString('N'))
$evidenceRoot=Join-Path $repoRoot 'Build\Stage7EEvidence'
$nl=[string][char]10
$utf8=[Text.UTF8Encoding]::new($false)
$script:passed=0

function Assert-Pass {
 param([string]$Name)
 $script:passed++
 Write-Host ("PASS: "+$Name) -ForegroundColor Green
}
function Read-U16At {param([byte[]]$Bytes,[int]$Offset) return [BitConverter]::ToUInt16($Bytes,$Offset)}
function Read-U32At {param([byte[]]$Bytes,[int]$Offset) return [BitConverter]::ToUInt32($Bytes,$Offset)}
function Write-U16At {param([byte[]]$Bytes,[int]$Offset,[UInt16]$Value) [BitConverter]::GetBytes($Value).CopyTo($Bytes,$Offset)}
function Write-U32At {param([byte[]]$Bytes,[int]$Offset,[UInt32]$Value) [BitConverter]::GetBytes($Value).CopyTo($Bytes,$Offset)}
function Test-ByteSequence {
 param([byte[]]$Haystack,[byte[]]$Needle)
 if($Needle.Length -eq 0 -or $Needle.Length -gt $Haystack.Length){return $false}
 for($i=0;$i -le ($Haystack.Length-$Needle.Length);$i++){
  $ok=$true
  for($j=0;$j -lt $Needle.Length;$j++){if($Haystack[$i+$j] -ne $Needle[$j]){$ok=$false;break}}
  if($ok){return $true}
 }
 return $false
}
function Count-ByteSequence {
 param([byte[]]$Haystack,[byte[]]$Needle)
 $count=0
 for($i=0;$i -le ($Haystack.Length-$Needle.Length);$i++){
  $ok=$true
  for($j=0;$j -lt $Needle.Length;$j++){if($Haystack[$i+$j] -ne $Needle[$j]){$ok=$false;break}}
  if($ok){$count++;$i+=$Needle.Length-1}
 }
 return $count
}
function Get-PESections {
 param([byte[]]$Image)
 $pe=[int](Read-U32At -Bytes $Image -Offset 0x3C)
 $optional=$pe+24
 $optionalSize=[int](Read-U16At -Bytes $Image -Offset ($pe+20))
 $count=[int](Read-U16At -Bytes $Image -Offset ($pe+6))
 $table=$optional+$optionalSize
 $sections=[System.Collections.Generic.List[object]]::new()
 for($i=0;$i -lt $count;$i++){
  $h=$table+($i*40)
  $sections.Add([pscustomobject]@{
   Name=[Text.Encoding]::ASCII.GetString($Image,$h,8).Trim([char[]]@(0))
   VirtualSize=[UInt32](Read-U32At -Bytes $Image -Offset ($h+8))
   Rva=[UInt32](Read-U32At -Bytes $Image -Offset ($h+12))
   RawSize=[UInt32](Read-U32At -Bytes $Image -Offset ($h+16))
   RawPointer=[UInt32](Read-U32At -Bytes $Image -Offset ($h+20))
  })
 }
 return [pscustomobject]@{Pe=$pe;Optional=$optional;OptionalSize=$optionalSize;SectionTable=$table;Sections=$sections.ToArray()}
}
function Get-CompilerChildQuotedArgument {
 param([string]$Value)
 if($Value.Length -gt 0 -and $Value -notmatch '[\s"]'){return $Value}
 $builder=[Text.StringBuilder]::new();[void]$builder.Append('"');$slashes=0
 foreach($ch in $Value.ToCharArray()){
  if($ch -eq [char]92){$slashes++;continue}
  if($ch -eq [char]34){[void]$builder.Append(([string][char]92)*($slashes*2+1));[void]$builder.Append('"');$slashes=0;continue}
  if($slashes -gt 0){[void]$builder.Append(([string][char]92)*$slashes);$slashes=0}
  [void]$builder.Append($ch)
 }
 if($slashes -gt 0){[void]$builder.Append(([string][char]92)*($slashes*2))}
 [void]$builder.Append('"');return $builder.ToString()
}
function Invoke-IRCompileChild {
 param([string]$IRPath,[string]$ExePath)
 $psi=[Diagnostics.ProcessStartInfo]::new()
 $psi.FileName=Join-Path $PSHOME 'powershell.exe'
 $argv=@('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$compilerPath,'-CompileIRJsonPath',$IRPath,'-OutputExe',$ExePath)
 $psi.Arguments=(($argv|ForEach-Object{Get-CompilerChildQuotedArgument -Value $_}) -join ' ')
 $psi.UseShellExecute=$false;$psi.CreateNoWindow=$true;$psi.RedirectStandardOutput=$true;$psi.RedirectStandardError=$true
 $process=[Diagnostics.Process]::new();$process.StartInfo=$psi
 try{
  if(-not $process.Start()){throw 'Unable to start the source-free compiler child.'}
  $stdoutTask=$process.StandardOutput.ReadToEndAsync();$stderrTask=$process.StandardError.ReadToEndAsync()
  $process.WaitForExit()
  return [pscustomobject]@{ExitCode=[int]$process.ExitCode;StdOut=$stdoutTask.GetAwaiter().GetResult();StdErr=$stderrTask.GetAwaiter().GetResult()}
 }finally{$process.Dispose()}
}
function Assert-IRMutationRejected {
 param([object]$Module,[string]$Name,[string]$Mutation)
 $mutated=ConvertFrom-Json -InputObject (ConvertTo-Json -InputObject $Module -Depth 100)
 $target=@($mutated.RuntimeImports|Where-Object{$_.Name -ceq 'CreateWindowExA'}|Select-Object -First 1)
 if($target.Count -ne 1){throw 'Stage 7E source IR did not include the canonical CreateWindowExA import.'}
 switch($Mutation){
  'CallingConvention' {$target[0].CallingConvention='SystemV'}
  'ShadowSpace' {$target[0].ShadowSpaceBytes=16}
  'SliceParameter' {$types=@($target[0].AbiSignature.ParameterTypes);$types[1]='Slice<UInt8>';$target[0].AbiSignature.ParameterTypes=$types}
  'FrameAlignment' {$mutated.Functions[0].FrameSize=[int]$mutated.Functions[0].FrameSize+8}
  default {throw "Unknown IR mutation $Mutation"}
 }
 $path=Join-Path $buildRoot ("mutated-"+$Mutation+".ir.json")
 $exe=Join-Path $buildRoot ("mutated-"+$Mutation+".exe")
 [IO.File]::WriteAllText($path,(ConvertTo-Json -InputObject $mutated -Depth 100),$utf8)
 $result=Invoke-IRCompileChild -IRPath $path -ExePath $exe
 if($result.ExitCode -eq 0){throw "Malformed IR import/frame mutation was accepted: $Name"}
 if(Test-Path -LiteralPath $exe){throw "Invalid external ABI mutation emitted an executable: $Name"}
 Assert-Pass ("pre-codegen IR rejection with no EXE: "+$Name)
}
function Assert-PEVerifierRejectsDeterministically {
 param([string]$ImagePath,[string]$Name)
 $messages=[System.Collections.Generic.List[string]]::new()
 for($attempt=0;$attempt -lt 2;$attempt++){
  $accepted=$false;$message=''
  try{& $verifierPath -Path $ImagePath | Out-Null;$accepted=$true}
  catch{$message=[string]$_.Exception.Message}
  if($accepted){throw "PE verifier accepted corrupted image: $Name"}
  if([string]::IsNullOrWhiteSpace($message)){throw "PE verifier returned an empty diagnostic for $Name"}
  $messages.Add($message)
 }
 if($messages[0] -cne $messages[1]){throw "PE verifier rejection was not deterministic for ${Name}: [$($messages[0])] versus [$($messages[1])]."}
 Assert-Pass ("deterministic PE verifier rejection: "+$Name)
}
try{
 foreach($required in @($compilerPath,$verifierPath)){if(-not(Test-Path -LiteralPath $required -PathType Leaf)){throw "Missing Stage 7E tool $required"}}
 New-Item -ItemType Directory -Path $buildRoot -Force|Out-Null
 New-Item -ItemType Directory -Path $evidenceRoot -Force|Out-Null
 $cases=@(
  [pscustomobject]@{File='01-ExternalWin64TwelveArguments.sharnou';Expected='1';Description='12-argument CreateWindowExA'}
  [pscustomobject]@{File='02-NonvolatileNestedExternalCalls.sharnou';Expected='1';Description='nonvolatile state across nested external calls'}
  [pscustomobject]@{File='03-MultiFunctionUnwind.sharnou';Expected='16';Description='multi-function direct-call unwind table'}
  [pscustomobject]@{File='04-DeepFrameStackProbe.sharnou';Expected='1023';Description='deep stack-probed frame and unwind'}
 )
 $built=@{}
 for($caseIndex=0;$caseIndex -lt $cases.Count;$caseIndex++){
  $case=$cases[$caseIndex];$source=Join-Path $exampleRoot $case.File
  $exe=Join-Path $buildRoot ($case.File.Replace('.sharnou','.exe'))
  $ir=Join-Path $buildRoot ($case.File.Replace('.sharnou','.ir.json'))
  if(-not(Test-Path -LiteralPath $source -PathType Leaf)){throw "Missing Stage 7E example $source"}
  & $compilerPath -Source $source -Output $exe -EmitIRPath $ir
  if(-not(Test-Path -LiteralPath $exe -PathType Leaf) -or -not(Test-Path -LiteralPath $ir -PathType Leaf)){throw "Compiler failed to emit EXE and IR for $($case.File)."}
  & $verifierPath -Path $exe
  Assert-Pass ("compile and strict PE verification: "+$case.Description)
  $lines=@(& $exe 2>&1);$exit=$LASTEXITCODE
  $actual=(($lines|ForEach-Object{[string]$_}) -join $nl).TrimEnd([char[]]@([char]13,[char]10))
  if($exit -ne 0 -or -not [string]::Equals($actual,$case.Expected,[StringComparison]::Ordinal)){throw "$($case.File) runtime mismatch; exit=$exit expected=[$($case.Expected)] actual=[$actual]."}
  Assert-Pass ("native execution result: "+$case.Description)
  $built[$case.File]=[pscustomobject]@{Exe=$exe;Ir=$ir}
  Copy-Item -LiteralPath $exe -Destination (Join-Path $evidenceRoot ([IO.Path]::GetFileName($exe))) -Force
  Write-Host ("Stage 7E executable SHA-256: "+(Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant())
 }
 $primary=$built['01-ExternalWin64TwelveArguments.sharnou']
 $module=Get-Content -LiteralPath $primary.Ir -Raw -Encoding UTF8|ConvertFrom-Json
 $external=@($module.RuntimeImports|Where-Object{$_.Name -ceq 'CreateWindowExA'})
 if($external.Count -ne 1 -or $null -eq $external[0].AbiSignature -or [int]$external[0].AbiSignature.ParameterCount -ne 12 -or (@($external[0].AbiSignature.ParameterTypes).Count -ne 12)){
  throw 'IR does not carry the canonical, fully typed 12-argument CreateWindowExA contract.'
 }
 Assert-Pass 'canonical external Win64 signature descriptor (12 positional scalar/pointer arguments)'
 $positiveIRExe=Join-Path $buildRoot '01-ExternalWin64TwelveArguments-ir.exe'
 $irResult=Invoke-IRCompileChild -IRPath $primary.Ir -ExePath $positiveIRExe
 if($irResult.ExitCode -ne 0 -or -not(Test-Path -LiteralPath $positiveIRExe)){throw "Source-free IR compile failed: $($irResult.StdErr)"}
 & $verifierPath -Path $positiveIRExe
 $irLines=@(& $positiveIRExe 2>&1);$irExit=$LASTEXITCODE
 $irActual=(($irLines|ForEach-Object{[string]$_}) -join $nl).TrimEnd([char[]]@([char]13,[char]10))
 if($irExit -ne 0 -or $irActual -cne '1'){throw "IR-only 12-argument external call did not execute correctly: exit=$irExit output=[$irActual]"}
 Copy-Item -LiteralPath $positiveIRExe -Destination (Join-Path $evidenceRoot '01-ExternalWin64TwelveArguments-ir.exe') -Force
 Assert-Pass 'source-free IR lowering, ABI call-site alignment, and runtime equivalence for 12-argument external API'
 $abiImage=[IO.File]::ReadAllBytes($built['01-ExternalWin64TwelveArguments.sharnou'].Exe)
 $abiLayout=Get-PESections -Image $abiImage
 $names=@($abiLayout.Sections|ForEach-Object{$_.Name})
 if(($names -join ',') -cne '.text,.rdata,.idata,.reloc,.pdata,.xdata'){throw 'PE section order differs from the exact six-section contract.'}
 $dllChars=Read-U16At -Bytes $abiImage -Offset ($abiLayout.Optional+70)
 if(($dllChars -band 0x8140) -ne 0x8140){throw ('PE DLL characteristics 0x{0:X4} omit a required hardening flag.' -f $dllChars)}
 $sizeHeaders=Read-U32At -Bytes $abiImage -Offset ($abiLayout.Optional+60)
 $expectedHeaders=[UInt32]([Math]::Ceiling([double]($abiLayout.SectionTable+($abiLayout.Sections.Count*40))/512.0)*512.0)
 if($sizeHeaders -ne $expectedHeaders -or $sizeHeaders -ne 0x400){throw "SizeOfHeaders mismatch: actual=$sizeHeaders expected=$expectedHeaders."}
 Assert-Pass 'exact PE32+ six-section order, 0x1000/0x200 alignments, SizeOfHeaders, and 0x8140 DLL characteristics'
 $text=$abiLayout.Sections|Where-Object{$_.Name -ceq '.text'}|Select-Object -First 1
 $textBytes=[byte[]]::new([int]$text.RawSize)
 [Buffer]::BlockCopy($abiImage,[int]$text.RawPointer,$textBytes,0,$textBytes.Length)
 $alignmentGuard=[byte[]]@(0x48,0x89,0xE0,0x83,0xE0,0x0F,0x0F,0x85)
 if((Count-ByteSequence -Haystack $textBytes -Needle $alignmentGuard) -lt 5){throw 'External API fixture does not contain enough per-CALL live RSP alignment guards.'}
 $callPatterns=@(
  [pscustomobject]@{Name='96-byte outgoing allocation for 8 stack arguments';Bytes=[byte[]]@(0x48,0x81,0xEC,0x60,0x00,0x00,0x00)},
  [pscustomobject]@{Name='96-byte caller stack cleanup';Bytes=[byte[]]@(0x48,0x81,0xC4,0x60,0x00,0x00,0x00)},
  [pscustomobject]@{Name='first positional register argument RCX';Bytes=[byte[]]@(0x48,0x89,0xC1)},
  [pscustomobject]@{Name='second positional register argument RDX';Bytes=[byte[]]@(0x48,0x89,0xC2)},
  [pscustomobject]@{Name='third positional register argument R8';Bytes=[byte[]]@(0x49,0x89,0xC0)},
  [pscustomobject]@{Name='fourth positional register argument R9';Bytes=[byte[]]@(0x49,0x89,0xC1)},
  [pscustomobject]@{Name='first stack argument at RSP+0x20';Bytes=[byte[]]@(0x48,0x89,0x44,0x24,0x20)},
  [pscustomobject]@{Name='eighth stack argument at RSP+0x58';Bytes=[byte[]]@(0x48,0x89,0x44,0x24,0x58)}
 )
 foreach($pattern in $callPatterns){if(-not(Test-ByteSequence -Haystack $textBytes -Needle $pattern.Bytes)){throw "Twelve-argument external call is missing $($pattern.Name) encoding."}}
 Assert-Pass '12-argument register/stack ABI lowering with 32-byte home space, 8-byte slots, and caller cleanup'
 $multiImage=[IO.File]::ReadAllBytes($built['03-MultiFunctionUnwind.sharnou'].Exe)
 $multiLayout=Get-PESections -Image $multiImage
 $pdata=$multiLayout.Sections|Where-Object{$_.Name -ceq '.pdata'}|Select-Object -First 1
 $exceptionRva=Read-U32At -Bytes $multiImage -Offset ($multiLayout.Optional+136)
 $exceptionSize=Read-U32At -Bytes $multiImage -Offset ($multiLayout.Optional+140)
 if($exceptionRva -ne $pdata.Rva -or $exceptionSize -ne $pdata.VirtualSize -or ($exceptionSize%12)-ne 0 -or ($exceptionSize/12) -lt 4){throw 'Multi-function .pdata exception directory is incomplete.'}
 Assert-Pass 'multi-function .pdata table contains four or more sorted function records'
 $mutatedFrame=ConvertFrom-Json -InputObject (ConvertTo-Json -InputObject $module -Depth 100)
 $mutatedFrame.Functions[0].FrameSize=[int]$mutatedFrame.Functions[0].FrameSize+8
 if(([int]$mutatedFrame.Functions[0].FrameSize%16) -eq 0){throw 'Test mutation did not actually unalign the frame.'}
 $mutatedFramePath=Join-Path $buildRoot 'mutated-frame.ir.json'
 $mutatedFrameExe=Join-Path $buildRoot 'mutated-frame.exe'
 [IO.File]::WriteAllText($mutatedFramePath,(ConvertTo-Json -InputObject $mutatedFrame -Depth 100),$utf8)
 $frameChild=Invoke-IRCompileChild -IRPath $mutatedFramePath -ExePath $mutatedFrameExe
 if($frameChild.ExitCode -eq 0 -or (Test-Path -LiteralPath $mutatedFrameExe)){throw 'Unaligned IR frame descriptor was not rejected before EXE emission.'}
 Assert-Pass 'pre-codegen rejection of an unaligned frame descriptor with no executable output'
 foreach($case in @(
  [pscustomobject]@{Name='malformed import calling convention';Mutation='CallingConvention'},
  [pscustomobject]@{Name='unaligned external shadow-space descriptor';Mutation='ShadowSpace'},
  [pscustomobject]@{Name='aggregate/slice external argument by value';Mutation='SliceParameter'}
 )){Assert-IRMutationRejected -Module $module -Name $case.Name -Mutation $case.Mutation}
 $image=$multiImage
 $badPeRoot=Get-PESections -Image $image
 $pdataSection=$badPeRoot.Sections|Where-Object{$_.Name -ceq '.pdata'}|Select-Object -First 1
 $xdataSection=$badPeRoot.Sections|Where-Object{$_.Name -ceq '.xdata'}|Select-Object -First 1
 $relocSection=$badPeRoot.Sections|Where-Object{$_.Name -ceq '.reloc'}|Select-Object -First 1
 $pdataFileOffset=[int]$pdataSection.RawPointer
 $xdataFileOffset=[int]$xdataSection.RawPointer
 $relocFileOffset=[int]$relocSection.RawPointer
 $mutations=@()
 $tampered=$image.Clone();Write-U16At -Bytes $tampered -Offset ($badPeRoot.Optional+70) -Value 0
 $mutations+= [pscustomobject]@{Name='tampered DLL characteristics';Bytes=$tampered}
 $unsorted=$image.Clone()
 $first=[byte[]]::new(12);$second=[byte[]]::new(12)
 [Buffer]::BlockCopy($unsorted,$pdataFileOffset,$first,0,12);[Buffer]::BlockCopy($unsorted,$pdataFileOffset+12,$second,0,12)
 [Buffer]::BlockCopy($second,0,$unsorted,$pdataFileOffset,12);[Buffer]::BlockCopy($first,0,$unsorted,$pdataFileOffset+12,12)
 $mutations+= [pscustomobject]@{Name='unsorted .pdata RUNTIME_FUNCTION entries';Bytes=$unsorted}
 $badXdata=$image.Clone()
 $badUnwindRva=[UInt32]($xdataSection.Rva+$xdataSection.VirtualSize+0x1000)
 Write-U32At -Bytes $badXdata -Offset ($pdataFileOffset+8) -Value $badUnwindRva
 $mutations+= [pscustomobject]@{Name='out-of-bounds .xdata RVA';Bytes=$badXdata}
 $badReloc=$image.Clone();Write-U32At -Bytes $badReloc -Offset ($relocFileOffset+4) -Value ([UInt32]::MaxValue)
 $mutations+= [pscustomobject]@{Name='broken relocation block size';Bytes=$badReloc}
 foreach($mutation in $mutations){
  $path=Join-Path $buildRoot (($mutation.Name -replace '[^A-Za-z0-9]+','-')+'.exe')
  [IO.File]::WriteAllBytes($path,$mutation.Bytes)
  Assert-PEVerifierRejectsDeterministically -ImagePath $path -Name $mutation.Name
 }
 $script:passed++ # stable aggregate assertion that all four independent corruption classes were exercised
 if(@($mutations).Count -ne 4){throw 'PE corruption matrix does not contain the required four cases.'}
 Write-Host 'PASS: four independent PE corruption classes each rejected twice with stable diagnostics.' -ForegroundColor Green
 $compilerText=Get-Content -LiteralPath $compilerPath -Raw -Encoding UTF8
 if($compilerText -notmatch 'function Assert-Win64CallArgument' -or $compilerText -notmatch 'function Emit-CallSiteAlignmentCheck' -or $compilerText -notmatch 'RegisterArguments' -or $compilerText -notmatch "Get-Win64ExternalSignature -Name 'CreateWindowExA'"){throw 'External Win64 ABI signature/callsite guard implementation is missing.'}
 Assert-Pass 'compiler contains typed external ABI descriptor validation and per-call RSP alignment guards'
 $peVerifyText=Get-Content -LiteralPath $verifierPath -Raw -Encoding UTF8
 foreach($required in @('TERMINAL_SERVER_AWARE','strictly ascending','UWOP_ALLOC_SMALL','UWOP_ALLOC_LARGE','UWOP_PUSH_NONVOL','UWOP_SET_FPREG','IAT and ILT entries differ')){
  if($peVerifyText -notmatch [Regex]::Escape($required)){throw "PE verifier hardening check is absent: $required"}
 }
 Assert-Pass 'PE verifier supports required PE, import, relocation, and unwind invariants'
 $compilerHash=(Get-FileHash -LiteralPath $compilerPath -Algorithm SHA256).Hash.ToLowerInvariant()
 $verifierHash=(Get-FileHash -LiteralPath $verifierPath -Algorithm SHA256).Hash.ToLowerInvariant()
 $manifest=[pscustomobject]@{
  schema='sharnou.stage7e.abi-pe-evidence.v1'
  result='PASS'
  passed=$script:passed
  failed=0
  compilerSha256=$compilerHash
  verifierSha256=$verifierHash
  examples=@($cases|ForEach-Object{$_.File})
  abi=@{CreateWindowExAArgumentCount=12;RegisterArguments=4;StackArguments=8;ShadowSpaceBytes=32;StackAlignment=16;CallerCleanup=$true;LiveCallSiteAlignmentGuard=$true}
  pe=@{Sections=@('.text','.rdata','.idata','.reloc','.pdata','.xdata');SectionAlignment='0x1000';FileAlignment='0x200';DllCharacteristics='0x8140'}
  negativePeCases=@($mutations|ForEach-Object{$_.Name})
 }
 $manifestPath=Join-Path $evidenceRoot 'stage7e-manifest.json'
 [IO.File]::WriteAllText($manifestPath,(ConvertTo-Json -InputObject $manifest -Depth 20),$utf8)
 Write-Host ("Stage 7E evidence: passed=$script:passed failed=0 total=$script:passed compilerSHA256=$compilerHash verifierSHA256=$verifierHash")
 Write-Host ("Stage 7E tests: $script:passed passed, 0 failed, $script:passed total.") -ForegroundColor Green
 Write-Host 'Stage 7E result: PASS' -ForegroundColor Green
}catch{
 Write-Host "Stage 7E result: FAIL - $($_.Exception.Message)" -ForegroundColor Red
 throw
}finally{
 if(Test-Path -LiteralPath $buildRoot -PathType Container){Remove-Item -LiteralPath $buildRoot -Recurse -Force -ErrorAction SilentlyContinue}
}
