[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$compilerPath = Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$peVerifierPath = Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$exampleRoot = Join-Path $repoRoot 'Examples\Stage7D'
$evidenceRoot = Join-Path $repoRoot 'Build\Stage7DEvidence'
$encoding = [System.Text.UTF8Encoding]::new($false)
$nl = [string][char]10
if (Test-Path -LiteralPath $evidenceRoot) { Remove-Item -LiteralPath $evidenceRoot -Recurse -Force }
$null = New-Item -ItemType Directory -Path $evidenceRoot -Force
$script:Passed = 0
$script:Failed = 0
$script:Executables = [System.Collections.Generic.List[object]]::new()
$script:IRExecutables = [System.Collections.Generic.List[object]]::new()
$script:IRFiles = [System.Collections.Generic.List[object]]::new()
function Record-Stage7D {
 param([string]$Name,[bool]$Pass,[string]$Detail='')
 if($Pass){$script:Passed++;Write-Host "PASS: $Name" -ForegroundColor Green}
 else{$script:Failed++;Write-Host "FAIL: $Name - $Detail" -ForegroundColor Red}
}
function Get-IRInstruction {
 param([object]$Module,[string]$Opcode)
 foreach($f in @($Module.Functions)){foreach($b in @($f.BasicBlocks)){foreach($i in @($b.Instructions)){if([string]$i.Op -ceq $Opcode){return $i}}}}
 return $null
}
function Get-IRRegisterByType {
 param([object]$Module,[string]$Type)
 foreach($f in @($Module.Functions)){foreach($b in @($f.BasicBlocks)){foreach($i in @($b.Instructions)){if($null -ne $i.Result -and [string]$i.Type -ceq $Type){return $i}}}}
 return $null
}
function Get-IRBlockWithTerminator {
 param([object]$Module,[string]$Opcode)
 foreach($f in @($Module.Functions)){foreach($b in @($f.BasicBlocks)){if($null -ne $b.Terminator -and [string]$b.Terminator.Op -ceq $Opcode){return [pscustomobject]@{Function=$f;Block=$b}}}}
 return $null
}
function Assert-IRShape {
 param([object]$Module,[string]$Fixture)
 if([string]$Module.IRKind -cne 'ModuleIR' -or [string]$Module.Schema -cne 'SharnouIR.v2'){throw 'Unexpected SharnouIR module schema/kind.'}
 if(@($Module.Functions).Count -lt 2 -or @($Module.Functions|Where-Object{$_.Name -ceq '__entry'}).Count -ne 1){throw 'IR must contain __entry and at least one declared function.'}
 foreach($table in @('StructLayouts','StringLiterals','ReadOnlyData','RuntimeImports')){if($null -eq $Module.PSObject.Properties[$table]){throw "ModuleIR v2 is missing $table."}}
 if(@($Module.StructLayouts).Count -ne @($Module.Structs).Count){throw 'StructLayouts table does not match Structs.'}
 if($null -eq $Module.Target -or $Module.Target.Architecture -cne 'AMD64' -or $Module.Target.OperatingSystem -cne 'Windows' -or $Module.Target.ObjectFormat -cne 'PE32+' -or $Module.Target.CallingConvention -cne 'Microsoft-x64' -or [int]$Module.Target.PointerSize -ne 8 -or $Module.Target.Endianness -cne 'Little'){throw 'Missing or invalid AMD64 Windows target descriptor.'}
 $poolIds=[System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
 foreach($literal in @($Module.StringLiterals)){if(-not $poolIds.Add([string]$literal.PoolId)){throw "Duplicate string pool id $($literal.PoolId)."}}
 $dataIds=[System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
 foreach($data in @($Module.ReadOnlyData)){if(-not $dataIds.Add([string]$data.PoolId) -or @($data.Bytes).Count -lt 1){throw 'ReadOnlyData has an invalid/duplicate pool entry.'}}
 if(@($Module.RuntimeImports).Count -lt 1){throw 'Runtime import descriptors are absent.'}
 $eagerLogical=@($Module.Functions|ForEach-Object{$_.BasicBlocks}|ForEach-Object{$_.Instructions}|Where-Object{$_.Op -in @('LogicalAnd','LogicalOr')})
 if($eagerLogical.Count -ne 0){throw 'Logical operators must lower to short-circuit CFG edges, not eager logical opcodes.'}
 foreach($function in @($Module.Functions)){foreach($block in @($function.BasicBlocks)){if($null -eq $block.Terminator -or [string]$block.Terminator.Op -ne 'CondBr'){continue};$condition=$block.Terminator.Condition;if($null -eq $condition -or [string]$condition.Kind -cne 'Reg' -or [string]$condition.Id -notmatch '^%v[0-9]+$' -or [string]$condition.Type -cne 'Boolean'){throw 'Every serialized CondBr must reference a typed Boolean %vN register.'}}}
 if($Fixture -ceq '04-StringLiteralPool.sharnou'){if(@($Module.StringLiterals).Count -ne 1 -or @($Module.ReadOnlyData|Where-Object{$_.PoolId -ceq 'str_0000'}).Count -ne 1 -or @($Module.ReadOnlyData|Where-Object{$_.PoolId -ceq 'runtime.print_newline'}).Count -ne 1){throw 'String literal or newline read-only-data pool is incomplete.'}}
 if($Fixture -ceq '01-NestedControlFlow.sharnou'){
  $logicalPhis=@($Module.Functions|ForEach-Object{$_.BasicBlocks}|ForEach-Object{$_.Instructions}|Where-Object{$_.Op -ceq 'Phi' -and $_.Type -ceq 'Boolean'})
  $markCalls=@($Module.Functions|ForEach-Object{$_.BasicBlocks}|ForEach-Object{$_.Instructions}|Where-Object{$_.Op -ceq 'CallDirect' -and $_.Metadata.Callee -ceq 'mark'})
  if($logicalPhis.Count -lt 2 -or $markCalls.Count -ne 3){throw 'Logical value expressions must lower to Phi CFG joins; two RHS calls and one direct control call must remain explicit.'}
 }
 if($Fixture -ceq '02-StructPointerCalls.sharnou'){
  $pairYFields=@($Module.Functions|ForEach-Object{$_.BasicBlocks}|ForEach-Object{$_.Instructions}|Where-Object{$_.Op -ceq 'FieldAddr' -and $_.Metadata.StructType -ceq 'Pair' -and $_.Metadata.FieldName -ceq 'y'})
  $pairFieldStores=@($Module.Functions|ForEach-Object{$_.BasicBlocks}|ForEach-Object{$_.Instructions}|Where-Object{$_.Op -ceq 'Store' -and $null -ne $_.Metadata.PSObject.Properties['PointeeStore'] -and [bool]$_.Metadata.PSObject.Properties['PointeeStore'].Value})
  $nullChecks=@($Module.Functions|ForEach-Object{$_.BasicBlocks}|ForEach-Object{$_.Instructions}|Where-Object{$_.Op -ceq 'NullCheck'})
  if($pairYFields.Count -lt 4 -or $pairFieldStores.Count -lt 2 -or $nullChecks.Count -lt 2){throw 'Struct direct field write and Ptr<Struct> arrow field read/write with NullCheck are not fully represented in IR.'}
 }
 if($Fixture -ceq '06-HeapByteInt64Arrays.sharnou'){
  $allocs=@($Module.Functions|ForEach-Object{$_.BasicBlocks}|ForEach-Object{$_.Instructions}|Where-Object{$_.Op -ceq 'ArrayAlloc'})
  if($allocs.Count -ne 2 -or @($allocs|Where-Object{$_.Type -match '^Array<'}).Count -ne 2){throw 'IR must retain both Byte[] and Int64[] heap allocations.'}
  if(@($Module.RuntimeImports|Where-Object{$_.Name -ceq 'HeapAlloc'}).Count -ne 1 -or @($Module.RuntimeImports|Where-Object{$_.Name -ceq 'GetProcessHeap'}).Count -ne 1){throw 'Heap runtime imports are missing.'}
 }
 if($Fixture -ceq '07-StringOperations.sharnou'){
  foreach($op in @('StringConcat','Substring','StringRangeCheck','StringIndex','RuntimeBuiltin')){if(@($Module.Functions|ForEach-Object{$_.BasicBlocks}|ForEach-Object{$_.Instructions}|Where-Object{$_.Op -ceq $op}).Count -eq 0){throw "IR string/runtime opcode $op is absent."}}
  if(@($Module.Functions|ForEach-Object{$_.BasicBlocks}|ForEach-Object{$_.Instructions}|Where-Object{$_.Op -ceq 'RuntimeBuiltin' -and $_.Metadata.Builtin -ceq 'StringEqual'}).Count -ne 1){throw 'StringEqual is not a typed RuntimeBuiltin.'}
 }
 if($Fixture -ceq '08-MultiWidthCasts.sharnou'){
  if(@($Module.Functions|ForEach-Object{$_.BasicBlocks}|ForEach-Object{$_.Instructions}|Where-Object{$_.Op -ceq 'CheckedCast'}).Count -lt 1 -or @($Module.Functions|ForEach-Object{$_.BasicBlocks}|ForEach-Object{$_.Instructions}|Where-Object{$_.Op -ceq 'TruncCast'}).Count -lt 1){throw 'IR checked and truncating casts were not both preserved.'}
 }
 if($Fixture -ceq '09-StructByReference.sharnou'){
  $call=@($Module.Functions|ForEach-Object{$_.BasicBlocks}|ForEach-Object{$_.Instructions}|Where-Object{$meta=$_.Metadata;$null -ne $meta -and $null -ne $meta.PSObject.Properties['Callee'] -and [string]$meta.Callee -ceq 'translate' -and $_.Op -ceq 'CallDirect'})
  if($call.Count -ne 1 -or @($call[0].Metadata.ByRefParameterIndices|Where-Object{[int]$_ -eq 0}).Count -ne 1 -or $call[0].Operands[0].Type -cne 'Ptr<Point>'){throw 'Struct call must preserve a typed by-reference Ptr<Point> operand.'}
 }
 if($Fixture -ceq '10-SliceHiddenReturn.sharnou'){
  $fn=@($Module.Functions|Where-Object{$_.Name -ceq 'makeWindow'}|Select-Object -First 1)
  $call=@($Module.Functions|ForEach-Object{$_.BasicBlocks}|ForEach-Object{$_.Instructions}|Where-Object{$meta=$_.Metadata;$null -ne $meta -and $null -ne $meta.PSObject.Properties['Callee'] -and $_.Op -ceq 'CallSRet' -and [string]$meta.Callee -ceq 'makeWindow'})
  if($fn.Count -ne 1 -or -not [bool]$fn[0].HasHiddenResultSlot -or $null -eq $fn[0].HiddenResultSlot -or [string]$fn[0].HiddenResultSlot.Kind -cne 'SliceResult' -or $call.Count -ne 1 -or $call[0].Type -cne 'Slice<Int64>'){throw 'Slice return must use a typed caller-provided hidden result slot and CallSRet.'}
 }
 if($Fixture -ceq '11-UInt64Maximum.sharnou'){
  $literal=@($Module.Functions|ForEach-Object{$_.BasicBlocks}|ForEach-Object{$_.Instructions}|Where-Object{$_.Op -ceq 'Const' -and $_.Type -ceq 'UInt64' -and [string]$_.Metadata.Constant -ceq '18446744073709551615'})
  if($literal.Count -ne 1){throw 'UInt64.MaxValue must survive IR constant serialization exactly.'}
 }
 if($Fixture -ceq '05-SretStructCall.sharnou'){
  $sretFunction=@($Module.Functions|Where-Object{$_.Name -ceq 'make_pair'}|Select-Object -First 1)
  $sretCall=Get-IRInstruction -Module $Module -Opcode 'CallSRet'
  if($sretFunction.Count -ne 1 -or -not [bool]$sretFunction[0].HasSret -or -not [bool]$sretFunction[0].HasHiddenResultSlot -or $null -eq $sretFunction[0].HiddenResultSlot){throw 'FunctionIR is missing explicit sret/hidden-result layout metadata.'}
  if($null -eq $sretCall -or [string]$sretCall.Type -cne 'Pair'){throw 'Module IR is missing a typed CallSRet instruction.'}
  if(@($sretFunction[0].Parameters).Count -ne 2 -or $sretFunction[0].Parameters[0].Register -cne 'RDX' -or $sretFunction[0].Parameters[1].Register -cne 'R8'){throw 'Sret hidden RCX argument did not shift user parameters to RDX/R8.'}
 }
 $registers=[System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
 $sawAlloca=$false;$sawLoad=$false;$sawStore=$false
 foreach($f in @($Module.Functions)){
  if([string]$f.IRKind -cne 'FunctionIR'){throw "Expected FunctionIR for $($f.Name)."}
  if([int]$f.FrameSize -lt 0x1000 -or ([int]$f.FrameSize%16) -ne 0 -or $null -eq $f.RegisterSlots){throw "Function $($f.Name) lacks aligned frame/register layout metadata."}
  if(@($f.BasicBlocks).Count -ne @($f.Blocks).Count -or @($f.BasicBlocks).Count -lt 2){throw "Function $($f.Name) lacks the canonical BasicBlocks table."}
  if($null -eq $f.PSObject.Properties['HasSret'] -or $null -eq $f.PSObject.Properties['HasHiddenResultSlot']){throw "Function $($f.Name) lacks return ABI metadata."}
  $registerMap=@{}
  foreach($slot in @($f.RegisterSlots)){
   if($registerMap.ContainsKey([string]$slot.Id)){throw "Duplicate RegisterSlots id $($slot.Id)."}
   $registerMap[[string]$slot.Id]=$slot
  }
  foreach($local in @($f.LocalSlots)){
   if([int]$local.Size -le 0 -or [int]$local.Alignment -le 0 -or [int]$local.Units -le 0 -or [int]$local.FrameOffset -ge 0){throw "Invalid local frame slot $($local.Name)."}
  }
  foreach($parameter in @($f.Parameters)){
   if($null -eq $parameter.Register -and $null -eq $parameter.StackOffset){throw "Parameter $($parameter.Name) has no ABI location."}
   if($null -eq $parameter.PSObject.Properties['FrameOffset']){throw "Parameter $($parameter.Name) has no frame mapping."}
  }
  if([string]$f.EntryBlock -cne 'entry'){throw "Missing entry block in $($f.Name)."}
  $canonicalBlocksJson=ConvertTo-Json -InputObject @($f.BasicBlocks) -Depth 80 -Compress
  $compatibilityBlocksJson=ConvertTo-Json -InputObject @($f.Blocks) -Depth 80 -Compress
  if($canonicalBlocksJson -cne $compatibilityBlocksJson){throw "Serialized BasicBlocks and compatibility Blocks differ in $($f.Name)."}
  $labels=[System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
  foreach($b in @($f.BasicBlocks)){
   if([string]$b.IRKind -cne 'BasicBlockIR'){throw "Expected BasicBlockIR for $($b.Label)."}
   if(-not $labels.Add([string]$b.Label)){throw "Duplicate block label in $($f.Name)."}
   if($null -eq $b.Terminator -or [string]$b.Terminator.Op -notin @('Br','CondBr','Ret')){throw "Block $($b.Label) has no unique terminator."}
   if($null -ne $b.PSObject.Properties['Actions']){throw 'Serialized BasicBlockIR must not contain AST Actions.'}
   if($null -ne $b.Terminator.PSObject.Properties['AstCondition']){throw 'Serialized terminators must not contain AstCondition.'}
   foreach($i in @($b.Instructions)){
    if($null -ne $i.Result){
     $id=[string]$i.Result
     if($id -notmatch '^%v[0-9]+$'){throw "Noncanonical SSA register $id."}
     if(-not $registers.Add("$($f.Name):$id")){throw "Duplicate SSA register $id."}
     if(-not $registerMap.ContainsKey($id) -or [string]$registerMap[$id].Type -cne [string]$i.Type){throw "RegisterSlots does not describe $id."}
    }
    if($i.Op -eq 'Alloca'){$sawAlloca=$true}
    if($i.Op -eq 'Load'){$sawLoad=$true}
    if($i.Op -eq 'Store'){$sawStore=$true}
    if($i.Op -ceq 'Const' -and [string]$i.Type -ceq 'String'){
     $pool=[string]$i.Metadata.PoolId
     if(-not $poolIds.Contains($pool)){throw "String constant has no self-contained pool id: $pool."}
    }
   }
  }
  if(-not $labels.Contains('entry') -or -not $labels.Contains('epilogue')){throw "Function $($f.Name) lacks entry/epilogue."}
  $functionDefinitions=@($f.BasicBlocks|ForEach-Object{$_.Instructions}|Where-Object{$null -ne $_.Result})
  if(@($f.RegisterSlots).Count -ne $functionDefinitions.Count){throw "RegisterSlots coverage mismatch in $($f.Name)."}
 }
 if(-not($sawAlloca -and $sawLoad -and $sawStore)){throw "Missing local allocation/load/store in $Fixture."}
}
function Assert-PELayout {
 param([string]$Path)
 $bytes=[IO.File]::ReadAllBytes($Path)
 if($bytes.Length -lt 0x400 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A){throw 'Missing/truncated MZ image.'}
 $pe=[BitConverter]::ToInt32($bytes,0x3C)
 if($pe -lt 0 -or $pe+24 -gt $bytes.Length -or $bytes[$pe] -ne 0x50 -or $bytes[$pe+1] -ne 0x45){throw 'Invalid PE signature.'}
 if([BitConverter]::ToUInt16($bytes,$pe+4) -ne 0x8664 -or [BitConverter]::ToUInt16($bytes,$pe+24) -ne 0x020B){throw 'PE is not AMD64 PE32+.'}
 $count=[BitConverter]::ToUInt16($bytes,$pe+6);if($count -ne 6){throw "Expected six sections, found $count."}
 $sectionTable=$pe+24+[BitConverter]::ToUInt16($bytes,$pe+20);$names=@()
 for($j=0;$j -lt $count;$j++){$h=$sectionTable+($j*40);$names+=([Text.Encoding]::ASCII.GetString($bytes,$h,8).Trim([char[]]@(0)))}
 $expected=@('.text','.rdata','.idata','.reloc','.pdata','.xdata')
 if(($names -join ',') -cne ($expected -join ',')){throw "Unexpected six-section layout: $($names -join ',')."}
 $opt=$pe+24;$exRva=[BitConverter]::ToUInt32($bytes,$opt+136);$exSize=[BitConverter]::ToUInt32($bytes,$opt+140)
 if($exRva -eq 0 -or $exSize -lt 12 -or ($exSize%12) -ne 0){throw 'Missing or malformed x64 exception directory.'}
 & $peVerifierPath -Path $Path
}
function ConvertTo-WindowsQuotedArgument {
 param([string]$Value)
 if($null -eq $Value){$Value=''}
 $builder=[System.Text.StringBuilder]::new()
 [void]$builder.Append('"')
 $slashes=0
 foreach($ch in $Value.ToCharArray()){
  if($ch -eq [char]92){$slashes++;continue}
  if($ch -eq [char]34){
   if($slashes -gt 0){[void]$builder.Append(([string][char]92)*($slashes*2+1))}
   else{[void]$builder.Append([char]92)}
   [void]$builder.Append([char]34);$slashes=0;continue
  }
  if($slashes -gt 0){[void]$builder.Append(([string][char]92)*$slashes);$slashes=0}
  [void]$builder.Append($ch)
 }
 if($slashes -gt 0){[void]$builder.Append(([string][char]92)*($slashes*2))}
 [void]$builder.Append('"')
 return $builder.ToString()
}
function Invoke-IRJsonCompileChild {
 param([string]$Compiler,[string]$IRPath,[string]$ExePath)
 $psi=[System.Diagnostics.ProcessStartInfo]::new()
 $hostExecutable = if ([int]$PSVersionTable.PSVersion.Major -ge 6) { Join-Path $PSHOME 'pwsh.exe' } else { Join-Path $PSHOME 'powershell.exe' }
 if([string]::IsNullOrWhiteSpace($hostExecutable) -or -not (Test-Path -LiteralPath $hostExecutable -PathType Leaf)){throw ('Unable to resolve the active PowerShell executable for source-free IR compilation. Expected: ' + $hostExecutable)}
 $psi.FileName=$hostExecutable
 $argv=@('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$Compiler,'-CompileIRJsonPath',$IRPath,'-OutputExe',$ExePath)
 $psi.Arguments=(($argv|ForEach-Object{ConvertTo-WindowsQuotedArgument -Value $_}) -join ' ')
 $psi.UseShellExecute=$false
 $psi.CreateNoWindow=$true
 $psi.RedirectStandardOutput=$true
 $psi.RedirectStandardError=$true
 $process=[System.Diagnostics.Process]::new()
 $process.StartInfo=$psi
 try{
  if(-not $process.Start()){throw 'Unable to start source-free IR compiler child process.'}
  $stdoutTask=$process.StandardOutput.ReadToEndAsync()
  $stderrTask=$process.StandardError.ReadToEndAsync()
  $timeoutMs = 300000
   if (-not $process.WaitForExit($timeoutMs)) {
    try { $process.Kill() } catch {}
    if (-not $process.WaitForExit(5000)) { throw 'Source-free IR compiler child did not terminate after timeout.' }
    throw ("Source-free IR compiler child exceeded the " + $timeoutMs + " ms deadline.")
   }
  $stdout=$stdoutTask.GetAwaiter().GetResult()
  $stderr=$stderrTask.GetAwaiter().GetResult()
  return [pscustomobject]@{ExitCode=[int]$process.ExitCode;StdOut=$stdout;StdErr=$stderr}
 }finally{$process.Dispose()}
}
function Invoke-Positive {
 param([object]$Case,[int]$Index)
 $source=Join-Path $exampleRoot $Case.File
 $exe=Join-Path $evidenceRoot ("positive-{0:D2}.exe" -f $Index)
 $ir=Join-Path $evidenceRoot ("positive-{0:D2}.ir.json" -f $Index)
 $irExe=Join-Path $evidenceRoot ("positive-{0:D2}-ir.exe" -f $Index)
 if(-not(Test-Path -LiteralPath $source -PathType Leaf)){throw "Missing example $source."}
 & $compilerPath -Source $source -Output $exe -EmitIRPath $ir
 if(-not(Test-Path -LiteralPath $exe -PathType Leaf) -or -not(Test-Path -LiteralPath $ir -PathType Leaf)){throw 'Compiler failed to emit source PE or IR dump.'}
 Assert-PELayout -Path $exe
 $module=Get-Content -LiteralPath $ir -Raw -Encoding UTF8|ConvertFrom-Json
 Assert-IRShape -Module $module -Fixture $Case.File
 $lines=@(& $exe 2>&1);$exit=$LASTEXITCODE
 $actual=(($lines|ForEach-Object{[string]$_}) -join $nl).TrimEnd([char[]]@([char]13,[char]10))
 if($exit -ne 0){throw "Source-path runtime exit $exit; output [$actual]."}
 if(-not [string]::Equals($actual,[string]$Case.Expected,[StringComparison]::Ordinal)){throw "Source-path expected [$($Case.Expected)], got [$actual]."}
 $child=Invoke-IRJsonCompileChild -Compiler $compilerPath -IRPath $ir -ExePath $irExe
 if($child.ExitCode -ne 0){throw "CompileIRJsonPath child exited $($child.ExitCode). stdout=[$($child.StdOut)] stderr=[$($child.StdErr)]"}
 if(-not(Test-Path -LiteralPath $irExe -PathType Leaf)){throw 'CompileIRJsonPath child returned success without creating an executable.'}
 Assert-PELayout -Path $irExe
 $irLines=@(& $irExe 2>&1);$irExit=$LASTEXITCODE
 $irActual=(($irLines|ForEach-Object{[string]$_}) -join $nl).TrimEnd([char[]]@([char]13,[char]10))
 if($irExit -ne 0){throw "IR-only runtime exit $irExit; output [$irActual]."}
 if(-not [string]::Equals($irActual,[string]$Case.Expected,[StringComparison]::Ordinal)){throw "IR-only expected [$($Case.Expected)], got [$irActual]."}
 Record-Stage7D -Name ("source-free IR compile/run: "+$Case.File) -Pass $true
 $script:IRExecutables.Add([pscustomobject]@{name=[IO.Path]::GetFileName($irExe);sha256=(Get-FileHash -LiteralPath $irExe -Algorithm SHA256).Hash;bytes=(Get-Item -LiteralPath $irExe).Length})
 $script:Executables.Add([pscustomobject]@{name=$Case.File;sha256=(Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash;bytes=(Get-Item -LiteralPath $exe).Length})
 $script:IRFiles.Add([pscustomobject]@{name=[IO.Path]::GetFileName($ir);sha256=(Get-FileHash -LiteralPath $ir -Algorithm SHA256).Hash;bytes=(Get-Item -LiteralPath $ir).Length})
 return $module
}
function Invoke-Mutation {
 param([object]$Baseline,[string]$Name,[scriptblock]$Mutation,[int]$Index)
 $module=(($Baseline|ConvertTo-Json -Depth 80)|ConvertFrom-Json)
 & $Mutation $module
 # Keep the legacy alias synchronized for semantic mutations so each adversarial
 # case reaches its intended verifier invariant. The alias-divergence case skips
 # this copy and proves the verifier rejects a selector-only BasicBlocks change.
 if($Name -cne 'BasicBlocks selector-view divergence'){
  foreach($function in @($module.Functions)){$function.Blocks=@($function.BasicBlocks)}
 }
 $ir=Join-Path $evidenceRoot ("mutation-{0:D2}.json" -f $Index)
 $exe=Join-Path $evidenceRoot ("mutation-{0:D2}.exe" -f $Index)
 [IO.File]::WriteAllText($ir,($module|ConvertTo-Json -Depth 80),$encoding)
 if(Test-Path -LiteralPath $exe){throw 'Mutation output path is not fresh.'}
 $child=Invoke-IRJsonCompileChild -Compiler $compilerPath -IRPath $ir -ExePath $exe
 if($child.ExitCode -eq 0){throw "CompileIRJsonPath accepted malformed mutation '$Name'."}
 if(Test-Path -LiteralPath $exe){throw "Mutation '$Name' left an EXE despite CompileIRJsonPath rejection."}
 $diagnostic=([string]$child.StdOut+[Environment]::NewLine+[string]$child.StdErr).Trim()
 if([string]::IsNullOrWhiteSpace($diagnostic)){throw "CompileIRJsonPath mutation '$Name' produced no diagnostic."}
}
$cases=@(
 [pscustomobject]@{File='01-NestedControlFlow.sharnou';Expected=('1'+$nl+'33');Name='nested CFG, Phi values, skipped RHS calls and direct pointer-call ABI'},
 [pscustomobject]@{File='02-StructPointerCalls.sharnou';Expected=('13'+$nl+'22'+$nl+'35'+$nl+'13');Name='struct field read/write, Ptr<Struct> arrow access, null guards and calls'},
 [pscustomobject]@{File='03-SliceTypedCalls.sharnou';Expected=('30'+$nl+'2'+$nl+'20');Name='Slice<Int64> bounds checks, calls and results'},
 [pscustomobject]@{File='04-StringLiteralPool.sharnou';Expected='IR-native';Name='string literal and read-only data pool'},
 [pscustomobject]@{File='05-SretStructCall.sharnou';Expected=('17'+$nl+'29');Name='sret struct-returning call and hidden-result ABI'},
 [pscustomobject]@{File='06-HeapByteInt64Arrays.sharnou';Expected=('4'+$nl+'65'+$nl+'90'+$nl+'0'+$nl+'2'+$nl+'5000000000'+$nl+'-7000000000');Name='heap Byte[] and Int64[] allocation, indexed access, stores and lengths'},
 [pscustomobject]@{File='07-StringOperations.sharnou';Expected=('Sharnou Compiler'+$nl+'16'+$nl+'83'+$nl+'104'+$nl+'Sharnou'+$nl+'1');Name='String concatenation, substring, char_at, length and runtime StringEqual'},
 [pscustomobject]@{File='08-MultiWidthCasts.sharnou';Expected=('255'+$nl+'-1'+$nl+'-1');Name='checked/truncating multi-width casts and signed widening'},
 [pscustomobject]@{File='09-StructByReference.sharnou';Expected=('40'+$nl+'13'+$nl+'27');Name='mutating internal struct parameter preserves caller-owned object storage'},
 [pscustomobject]@{File='10-SliceHiddenReturn.sharnou';Expected=('2'+$nl+'20'+$nl+'30');Name='Slice<T> hidden-result ABI transfers descriptor from callee to caller'},
 [pscustomobject]@{File='11-UInt64Maximum.sharnou';Expected='18446744073709551615';Name='UInt64.MaxValue literal survives AST, SharnouIR.v2 and native print'}
)
$modules=@()
for($i=0;$i -lt $cases.Count;$i++){try{$modules+=(Invoke-Positive -Case $cases[$i] -Index ($i+1));Record-Stage7D -Name $cases[$i].Name -Pass $true}catch{Record-Stage7D -Name $cases[$i].Name -Pass $false -Detail $_.Exception.Message}}
try{
 $allLabels=@($modules|ForEach-Object{$_.Functions}|ForEach-Object{$_.BasicBlocks}|ForEach-Object{$_.Label})
 foreach($prefix in @('if.then','if.else','if.merge','while.cond','while.body','while.exit')){if(@($allLabels|Where-Object{([string]$_).StartsWith($prefix,[StringComparison]::Ordinal)}).Count -eq 0){throw "No explicit $prefix CFG block found."}}
 Record-Stage7D -Name 'entry/if/while/epilogue CFG block families' -Pass $true
}catch{Record-Stage7D -Name 'entry/if/while/epilogue CFG block families' -Pass $false -Detail $_.Exception.Message}
try{
 $compilerText=Get-Content -LiteralPath $compilerPath -Raw
 $verifyAt=$compilerText.IndexOf('$null=Verify-SharnouIR -Module $script:SharnouIR',[StringComparison]::Ordinal)
 $codeAt=$compilerText.IndexOf('$script:Code = [System.Collections.Generic.List[byte]]::new()',[StringComparison]::Ordinal)
 if($verifyAt -lt 0 -or $codeAt -lt 0 -or $verifyAt -ge $codeAt){throw 'Mandatory verifier is not before machine-code initialization.'}
 Record-Stage7D -Name 'mandatory pre-codegen verifier placement' -Pass $true
  $selectorStart=$compilerText.IndexOf('function Emit-IRFunctionFromInstructions',[StringComparison]::Ordinal)
  $selectorEnd=$compilerText.IndexOf('function New-IRNativeContext',[StringComparison]::Ordinal)
  if($selectorStart -lt 0 -or $selectorEnd -le $selectorStart){throw 'Dedicated AST-free IR function selector is missing.'}
  $selectorText=$compilerText.Substring($selectorStart,$selectorEnd-$selectorStart)
  if($selectorText -match 'Emit-IRAction|Emit-Statement|Emit-IntegerExpression|AstCondition|\.Actions'){throw 'AST/action fallback leaked into the dedicated IR-native selector.'}
  if($compilerText -match '(?im)^function\s+Emit-IRAction\b|(?im)^function\s+Emit-IRFunction\s*\{'){throw 'Legacy Emit-IRAction/Emit-IRFunction code generators were not retired.'}
  $codegenStart=$compilerText.IndexOf('function Emit-IRInstruction',[StringComparison]::Ordinal)
  $codegenStop=$compilerText.IndexOf('if(-not [string]::IsNullOrWhiteSpace($VerifyIRJsonPath))',[StringComparison]::Ordinal)
  if($codegenStart -lt 0 -or $codegenStop -le $codegenStart){throw 'Cannot isolate native IR codegen region.'}
  $codegenText=$compilerText.Substring($codegenStart,$codegenStop-$codegenStart)
  if($codegenText -match 'Emit-IRAction|Emit-Statement|Emit-IntegerExpression|AstCondition|\.Actions'){throw 'AST/Action/AstCondition references remain in native IR codegen.'}
  $sourceLower=$compilerText.IndexOf('$script:SharnouIR=ConvertTo-SharnouIR',[StringComparison]::Ordinal)
  $sourceMode=$compilerText.IndexOf('$script:IRCompileMode=$true',$sourceLower,[StringComparison]::Ordinal)
  $backendCall=$compilerText.IndexOf('Emit-IRModuleFromInstructions -Module $script:SharnouIR',[StringComparison]::Ordinal)
  if($compilerText.IndexOf('-CompileIRJsonPath',[StringComparison]::Ordinal) -lt 0 -or $sourceLower -lt 0 -or $sourceMode -lt $sourceLower -or $backendCall -lt $sourceMode){throw 'Source and JSON modes do not converge on the verified AST-free backend.'}
  Record-Stage7D -Name 'unified source/IR AST-free codegen; legacy action emitter retired' -Pass $true
}catch{Record-Stage7D -Name 'mandatory pre-codegen verifier placement' -Pass $false -Detail $_.Exception.Message}
if($modules.Count -lt 2){
 Record-Stage7D -Name 'mutation prerequisites' -Pass $false -Detail 'Fewer than two valid positive IR modules.'
}else{
 $control=$modules[0];$struct=$modules[1];$string=$modules[3];$sret=$modules[4];$heap=$modules[5];$strings=$modules[6];$casts=$modules[7];$structByRef=$modules[8];$sliceRet=$modules[9];$uint64=$modules[10]
 try{$valid=Join-Path $evidenceRoot 'valid-injection.json';$noExe=Join-Path $evidenceRoot 'valid-injection.exe';[IO.File]::WriteAllText($valid,($control|ConvertTo-Json -Depth 80),$encoding);& $compilerPath -VerifyIRJsonPath $valid -Output $noExe;if(Test-Path $noExe){throw 'Valid verifier-only injection created an EXE.'};Record-Stage7D -Name 'valid injected IR passes without code generation' -Pass $true}catch{Record-Stage7D -Name 'valid injected IR passes without code generation' -Pass $false -Detail $_.Exception.Message}
 $mutations=@(
  [pscustomobject]@{Name='missing terminator';Module=$control;Edit={param($m)$m.Functions[0].BasicBlocks[0].Terminator=$null}},
  [pscustomobject]@{Name='unresolved branch target';Module=$control;Edit={param($m)$x=Get-IRBlockWithTerminator -Module $m -Opcode 'Br';if($null -eq $x){throw 'No branch terminator.'};$x.Block.Terminator.Target='__missing_7d_target'}},
  [pscustomobject]@{Name='undefined virtual register';Module=$control;Edit={param($m)$done=$false;foreach($f in $m.Functions){foreach($b in $f.BasicBlocks){foreach($i in $b.Instructions){if(@($i.Operands).Count -gt 0){$i.Operands[0].Id='%v999999';$done=$true;break}};if($done){break}};if($done){break}};if(-not $done){throw 'No operand found.'}}},
  [pscustomobject]@{Name='duplicate register definition';Module=$control;Edit={param($m)$defs=@();foreach($f in $m.Functions){foreach($b in $f.BasicBlocks){foreach($i in $b.Instructions){if($null -ne $i.Result){$defs+= $i}}}};if($defs.Count -lt 2){throw 'Insufficient definitions.'};$defs[1].Result=$defs[0].Result}},
  [pscustomobject]@{Name='Load pointee mismatch';Module=$control;Edit={param($m)$i=Get-IRInstruction -Module $m -Opcode 'Load';if($null -eq $i){throw 'No Load.'};$i.Type='__wrong_load_type__'}},
  [pscustomobject]@{Name='Store pointee/value mismatch';Module=$control;Edit={param($m)$i=Get-IRInstruction -Module $m -Opcode 'Store';$v=Get-IRRegisterByType -Module $m -Type 'Boolean';if($null -eq $i -or @($i.Operands).Count -ne 2 -or $null -eq $v){throw 'No Store or Boolean register.'};$i.Operands[1].Id=$v.Result;$i.Operands[1].Type='Boolean'}},
  [pscustomobject]@{Name='missing pointer-store NullCheck';Module=$struct;Edit={param($m)
   $done=$false
   foreach($f in $m.Functions){
    foreach($b in $f.BasicBlocks){
     for($ix=0;$ix -lt $b.Instructions.Count;$ix++){
      $store=$b.Instructions[$ix]
      $pointeeStoreFlag=$store.Metadata.PSObject.Properties['PointeeStore'];if($store.Op -ceq 'Store' -and $null -ne $pointeeStoreFlag -and [bool]$pointeeStoreFlag.Value -and @($store.Operands).Count -eq 2){
       $targetId=[string]$store.Operands[0].Id;$definition=$null
       foreach($bb in $f.BasicBlocks){foreach($candidate in $bb.Instructions){if($null -ne $candidate.Result -and [string]$candidate.Result -ceq $targetId){$definition=$candidate}}}
       if($null -ne $definition -and $definition.Op -ceq 'Load'){
        $guardIndex=-1
        for($g=0;$g -lt $ix;$g++){if($b.Instructions[$g].Op -ceq 'NullCheck' -and @($b.Instructions[$g].Operands).Count -eq 1 -and $b.Instructions[$g].Operands[0].Id -ceq $targetId){$guardIndex=$g;break}}
        if($guardIndex -ge 0){
         $remaining=@()
         for($g=0;$g -lt $b.Instructions.Count;$g++){if($g -ne $guardIndex){$remaining+=,$b.Instructions[$g]}}
         $b.Instructions=$remaining;$done=$true;break
        }
       }
      }
     }
     if($done){break}
    }
    if($done){break}
   }
   if(-not $done){throw 'No pointer-store NullCheck found to remove.'}
  }},
  [pscustomobject]@{Name='CondBr non-Boolean condition';Module=$control;Edit={param($m)$x=Get-IRBlockWithTerminator -Module $m -Opcode 'CondBr';$v=Get-IRRegisterByType -Module $m -Type 'Int32';if($null -eq $x -or $null -eq $v){throw 'No CondBr or Int32 register.'};$x.Block.Terminator.Condition.Id=$v.Result;$x.Block.Terminator.Condition.Type='Int32'}},
  [pscustomobject]@{Name='Ret return type mismatch';Module=$control;Edit={param($m)$f=@($m.Functions|Where-Object{$_.Name -cne '__entry'}|Select-Object -First 1)[0];$v=Get-IRRegisterByType -Module $m -Type 'Boolean';if($null -eq $f -or $null -eq $v){throw 'No function or Boolean register.'};$b=@($f.BasicBlocks|Where-Object{$_.Label -ceq 'epilogue'}|Select-Object -First 1)[0];if($null -eq $b){throw 'No epilogue.'};$b.Terminator.Operand.Id=$v.Result;$b.Terminator.Operand.Type='Boolean'}},
  [pscustomobject]@{Name='invalid struct field offset';Module=$struct;Edit={param($m)$i=Get-IRInstruction -Module $m -Opcode 'FieldAddr';if($null -eq $i){throw 'No FieldAddr.'};$i.Metadata.Offset=[int]$i.Metadata.Offset+1}},
   [pscustomobject]@{Name='divergent StructLayouts field offset';Module=$struct;Edit={param($m)if(@($m.StructLayouts).Count -eq 0 -or @($m.StructLayouts[0].Fields).Count -eq 0){throw 'No serialized struct field.'};$m.StructLayouts[0].Fields[0].Offset=[int]$m.StructLayouts[0].Fields[0].Offset+1}},
   [pscustomobject]@{Name='missing RuntimeImports table';Module=$control;Edit={param($m)$m.PSObject.Properties.Remove('RuntimeImports')|Out-Null}},
   [pscustomobject]@{Name='misaligned function frame';Module=$control;Edit={param($m)$m.Functions[0].FrameSize=[int]$m.Functions[0].FrameSize+1}},
   [pscustomobject]@{Name='duplicate runtime IAT offset';Module=$control;Edit={param($m)if(@($m.RuntimeImports).Count -lt 2){throw 'Insufficient runtime imports.'};$m.RuntimeImports[1].IatOffset=$m.RuntimeImports[0].IatOffset}},
   [pscustomobject]@{Name='missing virtual-register frame slot';Module=$control;Edit={param($m)$f0=$m.Functions[0];if(@($f0.RegisterSlots).Count -lt 2){throw 'Insufficient register slots.'};$f0.RegisterSlots=@($f0.RegisterSlots|Select-Object -Skip 1)}},
   [pscustomobject]@{Name='missing hidden sret descriptor';Module=$sret;Edit={param($m)$fn=@($m.Functions|Where-Object{$_.Name -ceq 'make_pair'})[0];if($null -eq $fn){throw 'Missing make_pair.'};$fn.PSObject.Properties.Remove('HiddenResultSlot')|Out-Null}},
   [pscustomobject]@{Name='unsupported indirect function call opcode';Module=$sret;Edit={param($m)$i=Get-IRInstruction -Module $m -Opcode 'CallSRet';if($null -eq $i){throw 'No struct-returning call.'};$i.Op='CallIndirect'}},
   [pscustomobject]@{Name='struct by-reference argument loses pointer metadata';Module=$structByRef;Edit={param($m)$i=Get-IRInstruction -Module $m -Opcode 'CallDirect'|Where-Object{$_.Metadata.Callee -ceq 'translate'}|Select-Object -First 1;if($null -eq $i){throw 'No translate call.'};$i.Metadata.ByRefParameterIndices=@()}},
   [pscustomobject]@{Name='Slice hidden result changed to direct call';Module=$sliceRet;Edit={param($m)$i=Get-IRInstruction -Module $m -Opcode 'CallSRet'|Where-Object{$_.Metadata.Callee -ceq 'makeWindow'}|Select-Object -First 1;if($null -eq $i){throw 'No Slice CallSRet.'};$i.Op='CallDirect'}},
   [pscustomobject]@{Name='UInt64 maximum literal truncated in IR';Module=$uint64;Edit={param($m)$i=$null;foreach($f in $m.Functions){foreach($b in $f.BasicBlocks){$i=@($b.Instructions|Where-Object{$_.Op -ceq 'Const' -and $_.Type -ceq 'UInt64'}|Select-Object -First 1)[0];if($null -ne $i){break}};if($null -ne $i){break}};if($null -eq $i){throw 'No UInt64 literal.'};$i.Metadata.Constant='18446744073709551616'}},
   [pscustomobject]@{Name='wrong hidden sret register';Module=$sret;Edit={param($m)$fn=@($m.Functions|Where-Object{$_.Name -ceq 'make_pair'})[0];$fn.HiddenResultSlot.AbiRegister='RDX'}},
   [pscustomobject]@{Name='wrong shifted sret parameter register';Module=$sret;Edit={param($m)$fn=@($m.Functions|Where-Object{$_.Name -ceq 'make_pair'})[0];$fn.Parameters[0].Register='RCX'}},
   [pscustomobject]@{Name='tampered pooled string byte';Module=$string;Edit={param($m)$item=@($m.ReadOnlyData|Where-Object{$_.PoolId -ceq 'str_0000'})[0];if($null -eq $item){throw 'Missing string pool data.'};$item.Bytes[0]=[int]$item.Bytes[0]+1}},
   [pscustomobject]@{Name='runtime import missing caller cleanup';Module=$control;Edit={param($m)$m.RuntimeImports[0].CallerStackCleanup=$false}},
   [pscustomobject]@{Name='tampered canonical runtime import DLL';Module=$control;Edit={param($m)$m.RuntimeImports[0].Dll='USER32.dll'}},
   [pscustomobject]@{Name='tampered RuntimeBuiltin signature';Module=$strings;Edit={param($m)$i=Get-IRInstruction -Module $m -Opcode 'RuntimeBuiltin';if($null -eq $i){throw 'No RuntimeBuiltin.'};$i.Metadata.ParameterTypes=@('Int32')}},
   [pscustomobject]@{Name='tampered RuntimeBuiltin import closure';Module=$strings;Edit={param($m)$i=Get-IRInstruction -Module $m -Opcode 'RuntimeBuiltin';if($null -eq $i){throw 'No RuntimeBuiltin.'};$i.Metadata.RuntimeImports=@('HeapAlloc')}},
   [pscustomobject]@{Name='tampered StringRangeCheck operation';Module=$strings;Edit={param($m)$i=Get-IRInstruction -Module $m -Opcode 'StringRangeCheck';if($null -eq $i){throw 'No StringRangeCheck.'};$i.Metadata.Operation='Index'}},
   [pscustomobject]@{Name='removed Substring range guard';Module=$strings;Edit={param($m)$done=$false;foreach($f in $m.Functions){foreach($b in $f.BasicBlocks){for($j=0;$j -lt $b.Instructions.Count;$j++){if($b.Instructions[$j].Op -ceq 'StringRangeCheck'){$remaining=@();for($k=0;$k -lt $b.Instructions.Count;$k++){if($k -ne $j){$remaining+=,$b.Instructions[$k]}};$b.Instructions=$remaining;$done=$true;break}};if($done){break}};if($done){break}};if(-not $done){throw 'No StringRangeCheck.'}}},
   [pscustomobject]@{Name='tampered ArrayAlloc element type';Module=$heap;Edit={param($m)$i=Get-IRInstruction -Module $m -Opcode 'ArrayAlloc';if($null -eq $i){throw 'No ArrayAlloc.'};$i.Metadata.ElementType='String'}},
   [pscustomobject]@{Name='BasicBlocks selector-view divergence';Module=$control;Edit={param($m)$m.Functions[0].BasicBlocks[0].Label='__tampered_selector_only_block'}}
 )
 for($i=0;$i -lt $mutations.Count;$i++){try{Invoke-Mutation -Baseline $mutations[$i].Module -Name $mutations[$i].Name -Mutation $mutations[$i].Edit -Index ($i+1);Record-Stage7D -Name "reject $($mutations[$i].Name) before EXE emission" -Pass $true}catch{Record-Stage7D -Name "reject $($mutations[$i].Name) before EXE emission" -Pass $false -Detail $_.Exception.Message}}
}
$manifest=[pscustomobject]@{schema='sharnou.stage7d.self-contained-ir.v2';passed=$script:Passed;failed=$script:Failed;total=$script:Passed+$script:Failed;executables=$script:Executables.ToArray();irExecutables=$script:IRExecutables.ToArray();irFiles=$script:IRFiles.ToArray()}
[IO.File]::WriteAllText((Join-Path $evidenceRoot 'stage7d-typed-cfg-ir-evidence.json'),($manifest|ConvertTo-Json -Depth 12),$encoding)
Write-Host ("Stage 7D tests: {0} passed, {1} failed, {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
if($script:Failed -ne 0){throw 'One or more Stage 7D typed CFG IR tests failed.'}
Write-Host 'Stage 7D SharnouIR v2 and pre-codegen verifier result: PASS' -ForegroundColor Green
$global:LASTEXITCODE=0
