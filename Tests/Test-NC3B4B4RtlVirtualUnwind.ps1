[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

$repoRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compiler=Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$build=Join-Path $repoRoot 'Build\NC3B\SEH4B2'
$head=(git -C $repoRoot rev-parse HEAD).Trim()
if($env:SHARNOU_EXACT_HEAD_SHA -and $head -cne $env:SHARNOU_EXACT_HEAD_SHA){throw 'NC.3B.4B.4 is not running at the bound exact source head.'}
if($head -notmatch '^[a-f0-9]{40}$'){throw 'Invalid exact source commit.'}
if([Environment]::Is64BitProcess -ne $true -or $env:PROCESSOR_ARCHITECTURE -cne 'AMD64'){throw 'B4.4 must run in a native AMD64 Windows process.'}

$script:passed=0;$script:failed=0
$script:assertions=[Collections.Generic.List[object]]::new()
function Record-Result([string]$Name,[bool]$Success,[string]$Detail=''){
 $script:assertions.Add([pscustomobject]@{name=$Name;result=if($Success){'PASS'}else{'FAIL'};detail=$Detail})
 if($Success){$script:passed++;Write-Host "PASS: $Name"}else{$script:failed++;Write-Host "FAIL: $Name — $Detail"}
}
function Add-Checked([UInt64]$A,[UInt64]$B,[string]$Name){
 $sum=$A+$B
 if($sum -lt $A -or $sum -gt [UInt64]::MaxValue){throw "$Name address arithmetic overflow"}
 return [UInt64]$sum
}
function Align-16([IntPtr]$Pointer){
 $v=[UInt64]$Pointer.ToInt64()
 return [IntPtr]([Int64](($v+15) -band ([UInt64]::MaxValue-15)))
}
function Get-ContextRegisterOffset([int]$Register){
 switch($Register){
  3 { return 0x90 } # RBX
  5 { return 0xA0 } # RBP
  6 { return 0xA8 } # RSI
  7 { return 0xB0 } # RDI
  12 { return 0xD8 } # R12
  13 { return 0xE0 } # R13
  14 { return 0xE8 } # R14
  15 { return 0xF0 } # R15
  default { throw "Unsupported saved nonvolatile register in B4.4 context fixture: $Register" }
 }
}
function New-UnwindContext {
 param(
  [Parameter(Mandatory=$true)][IntPtr]$ModuleBase,
  [Parameter(Mandatory=$true)][UInt32]$ControlPcRva,
  [Parameter(Mandatory=$true)][object]$ManifestRecord
 )
 $operations=@($ManifestRecord.operation_records)
 $allocOps=@($operations|Where-Object {$_.opcode -in @('UWOP_ALLOC_LARGE','UWOP_ALLOC_SMALL')})
 if($allocOps.Count -ne 1){throw "$($ManifestRecord.symbol): B4.4 requires exactly one stack allocation unwind operation"}
 $allocation=[UInt64]$allocOps[0].stack_offset
 if($allocation -eq 0 -or ($allocation % 8) -ne 0){throw "$($ManifestRecord.symbol): unsupported allocation size $allocation"}
 $pushOps=@($operations|Where-Object {$_.opcode -ceq 'UWOP_PUSH_NONVOL'}|Sort-Object -Property code_offset -Descending)
 $frameRegister=[int]$ManifestRecord.frame_register
 $frameOffset=[int]$ManifestRecord.frame_offset
 if($frameRegister -ne 5 -or $frameOffset -ne 15){throw "$($ManifestRecord.symbol): unexpected frame register profile"}
 $contextBytes=0x4D0
 $contextRaw=[Runtime.InteropServices.Marshal]::AllocHGlobal($contextBytes+32)
 $context=[IntPtr]::Zero
 $stackRaw=[IntPtr]::Zero
 $stack=[IntPtr]::Zero
 try{
  $context=Align-16 $contextRaw
  $stackNeed=[UInt64]0x100+$allocation+([UInt64]$pushOps.Count*8)+8+[UInt64]0x1000
  if($stackNeed -gt [UInt32]::MaxValue){throw 'Synthetic stack buffer size exceeds supported bounds'}
  $stackRaw=[Runtime.InteropServices.Marshal]::AllocHGlobal([Int32]($stackNeed+32))
  $stack=Align-16 $stackRaw
  $zero=[byte[]]::new($contextBytes)
  [Runtime.InteropServices.Marshal]::Copy($zero,0,$context,$contextBytes)

  # AMD64 CONTEXT, SDK-defined offsets: ContextFlags 0x30; RSP 0x98;
  # RBP 0xA0; RSI 0xA8; RDI 0xB0; RIP 0xF8; total structure 0x4D0.
  [Runtime.InteropServices.Marshal]::WriteInt32($context,0x30,0x00100003) # CONTEXT_AMD64 | CONTROL | INTEGER
  $initialRsp=[UInt64]($stack.ToInt64()+0x100)
  if(($initialRsp -band 0xF) -ne 0){throw 'Synthetic body RSP is not 16-byte aligned'}
  $initialRbp=Add-Checked $initialRsp ([UInt64]($frameOffset*16)) 'RBP frame register'
  [Runtime.InteropServices.Marshal]::WriteInt64($context,0x98,[Int64]$initialRsp)
  [Runtime.InteropServices.Marshal]::WriteInt64($context,0xA0,[Int64]$initialRbp)
  [Runtime.InteropServices.Marshal]::WriteInt64($context,0xF8,[Int64](Add-Checked ([UInt64]$ModuleBase.ToInt64()) ([UInt64]$ControlPcRva) 'ControlPc'))

  $savedBase=Add-Checked $initialRsp $allocation 'saved register stack area'
  $savedValues=[Collections.Generic.Dictionary[int,UInt64]]::new()
  for($i=0;$i -lt $pushOps.Count;$i++){
   $register=[int]$pushOps[$i].register
   $regValue=[UInt64](0x1111000000000000 + ($register*0x100 + $i + 1))
   $savedValues.Add($register,$regValue)
   $slot=Add-Checked $savedBase ([UInt64]($i*8)) 'saved nonvolatile slot'
   [Runtime.InteropServices.Marshal]::WriteInt64([IntPtr]([Int64]$slot),0,[Int64]$regValue)
  }
  $returnRva=[UInt64]$ManifestRecord.function_begin_rva+[UInt64]$ManifestRecord.prologue_size+8
  $returnAddress=Add-Checked ([UInt64]$ModuleBase.ToInt64()) $returnRva 'synthetic caller return address'
  $returnSlot=Add-Checked $savedBase ([UInt64]($pushOps.Count*8)) 'synthetic return slot'
  [Runtime.InteropServices.Marshal]::WriteInt64([IntPtr]([Int64]$returnSlot),0,[Int64]$returnAddress)

  return [pscustomobject]@{
   context=$context
   context_raw=$contextRaw
   stack=$stack
   stack_raw=$stackRaw
   rsp=$initialRsp
   rbp=$initialRbp
   allocation=$allocation
   push_count=$pushOps.Count
   saved_values=$savedValues
   expected_return=$returnAddress
   expected_establisher=([UInt64]($initialRbp-[UInt64]($frameOffset*16)))
  }
 }catch{
  if($contextRaw -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::FreeHGlobal($contextRaw)}
  if($stackRaw -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::FreeHGlobal($stackRaw)}
  throw
 }
}

$nativeSource=@'
using System;
using System.Runtime.InteropServices;
public static class SharnouNativeRtlVirtualUnwind
{
    [DllImport("kernel32.dll", EntryPoint="LoadLibraryW", CharSet=CharSet.Unicode, SetLastError=true)]
    public static extern IntPtr LoadLibraryW(string path);
    [DllImport("kernel32.dll", EntryPoint="FreeLibrary", SetLastError=true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool FreeLibrary(IntPtr module);
    [DllImport("kernel32.dll", EntryPoint="RtlLookupFunctionEntry", ExactSpelling=true)]
    public static extern IntPtr RtlLookupFunctionEntry(ulong controlPc, out ulong imageBase, IntPtr historyTable);
    [DllImport("kernel32.dll", EntryPoint="RtlVirtualUnwind", ExactSpelling=true)]
    public static extern IntPtr RtlVirtualUnwind(
        uint handlerType,
        ulong imageBase,
        ulong controlPc,
        IntPtr functionEntry,
        IntPtr contextRecord,
        out IntPtr handlerData,
        out ulong establisherFrame,
        IntPtr contextPointers);
}
'@

try{
 if(-not ('SharnouNativeRtlVirtualUnwind' -as [type])){Add-Type -TypeDefinition $nativeSource -Language CSharp}
 New-Item -ItemType Directory -Path $build -Force|Out-Null
 # The workflow's predecessor B2 step has already generated and qualified this exact-head fixture.
 if(-not(Test-Path -LiteralPath (Join-Path $build 'SEHHandlerDataProbe.dll'))){throw 'Qualified B2 PE fixture is missing.'}
 if(-not(Test-Path -LiteralPath (Join-Path $build 'SEHHandlerDataProbe.dll.unwindinfo.json'))){throw 'Qualified B2 manifest v3 is missing.'}
 if(-not(Test-Path -LiteralPath (Join-Path $build 'SEHHandlerDataProbe.dll.unwind-linkmap.json'))){throw 'Qualified B2 PE link-map v3 is missing.'}

 $dllPath=Join-Path $build 'SEHHandlerDataProbe.dll'
 $manifest=Get-Content ($dllPath+'.unwindinfo.json') -Raw|ConvertFrom-Json
 $link=Get-Content ($dllPath+'.unwind-linkmap.json') -Raw|ConvertFrom-Json
 $module=[SharnouNativeRtlVirtualUnwind]::LoadLibraryW($dllPath)
 if($module -eq [IntPtr]::Zero){throw "LoadLibraryW failed for B2 PE fixture: Win32=$([Runtime.InteropServices.Marshal]::GetLastWin32Error())"}
 try{
  $moduleBase=[UInt64]$module.ToInt64()
  Record-Result 'B2 test module is loaded into a native AMD64 Windows process' ($moduleBase -ne 0 -and [Environment]::Is64BitProcess -and $env:PROCESSOR_ARCHITECTURE -ceq 'AMD64') ("ImageBase=0x{0:X}" -f $moduleBase)

  foreach($record in $manifest.records){
   $mapEntry=@($link.functions|Where-Object {$_.function_id -ceq $record.function_id})[0]
   $controlOffset=[UInt64]$record.prologue_size
   $controlRva=[UInt64]$record.function_begin_rva+$controlOffset
   if($controlRva -ge [UInt64]$record.function_end_rva){throw "$($record.symbol): no body instruction after the declared prologue"}
   $controlPc=Add-Checked $moduleBase $controlRva 'runtime ControlPc'
   $imageBaseOut=[UInt64]0
   $functionEntry=[SharnouNativeRtlVirtualUnwind]::RtlLookupFunctionEntry($controlPc,[ref]$imageBaseOut,[IntPtr]::Zero)
   if($functionEntry -eq [IntPtr]::Zero){throw "$($record.symbol): RtlLookupFunctionEntry returned null"}
   $entryBegin=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($functionEntry,0)
   $entryEnd=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($functionEntry,4)
   $entryUnwind=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($functionEntry,8)
   Record-Result "RtlLookupFunctionEntry finds $($record.symbol) in the loaded image" ($imageBaseOut -eq $moduleBase -and $entryBegin -eq [UInt32]$record.function_begin_rva -and $entryEnd -eq [UInt32]$record.function_end_rva -and $entryUnwind -eq [UInt32]$mapEntry.unwind_rva)

   $expectedFlags=[int]$record.handler_flags
   $handlerTypes=if($expectedFlags -eq 1){@(1,2)}elseif($expectedFlags -eq 2){@(2,1)}elseif($expectedFlags -eq 3){@(1,2)}else{@(0)}
   foreach($handlerType in $handlerTypes){
    $frame=New-UnwindContext -ModuleBase $module -ControlPcRva ([UInt32]$controlRva) -ManifestRecord $record
    try{
     $handlerData=[IntPtr]::Zero
     $establisher=[UInt64]0
     $handler=[SharnouNativeRtlVirtualUnwind]::RtlVirtualUnwind(
      [UInt32]$handlerType,$moduleBase,[UInt64]$controlPc,$functionEntry,$frame.context,
      [ref]$handlerData,[ref]$establisher,[IntPtr]::Zero
     )
     if(($expectedFlags -band $handlerType) -ne 0){
      $expectedHandler=Add-Checked $moduleBase ([UInt64]$record.handler_rva) 'expected HandlerRoutine'
      $expectedData=Add-Checked $moduleBase ([UInt64]$mapEntry.unwind_rva+[UInt64]$record.handler_data_offset) 'expected HandlerData'
      Record-Result "RtlVirtualUnwind HandlerType=$handlerType returns $($record.symbol) HandlerRoutine" ([UInt64]$handler.ToInt64() -eq $expectedHandler) ("returned=0x{0:X} expected=0x{1:X}" -f [UInt64]$handler.ToInt64(),$expectedHandler)
      Record-Result "RtlVirtualUnwind HandlerType=$handlerType returns exact $($record.symbol) HandlerData" ([UInt64]$handlerData.ToInt64() -eq $expectedData) ("returned=0x{0:X} expected=0x{1:X}" -f [UInt64]$handlerData.ToInt64(),$expectedData)
     }else{
      Record-Result "RtlVirtualUnwind rejects mismatched HandlerType=$handlerType for $($record.symbol)" ($handler -eq [IntPtr]::Zero -and $handlerData -eq [IntPtr]::Zero)
     }
     Record-Result "RtlVirtualUnwind computes the exact establisher frame for $($record.symbol)" ($establisher -eq $frame.expected_establisher) ("actual=0x{0:X} expected=0x{1:X}" -f $establisher,$frame.expected_establisher)
     $contextRsp=[UInt64][Runtime.InteropServices.Marshal]::ReadInt64($frame.context,0x98)
     $contextRip=[UInt64][Runtime.InteropServices.Marshal]::ReadInt64($frame.context,0xF8)
     $expectedRsp=$frame.rsp+$frame.allocation+([UInt64]$frame.push_count*8)+8
     Record-Result "RtlVirtualUnwind restores caller RSP/RIP for $($record.symbol)" ($contextRsp -eq $expectedRsp -and $contextRip -eq $frame.expected_return) ("RSP=0x{0:X}/0x{1:X}; RIP=0x{2:X}/0x{3:X}" -f $contextRsp,$expectedRsp,$contextRip,$frame.expected_return)
     foreach($register in $frame.saved_values.Keys){
      $offset=Get-ContextRegisterOffset -Register $register
      $actual=[UInt64][Runtime.InteropServices.Marshal]::ReadInt64($frame.context,$offset)
      $expected=[UInt64]$frame.saved_values[$register]
      Record-Result "RtlVirtualUnwind restores nonvolatile register $register for $($record.symbol)" ($actual -eq $expected) ("actual=0x{0:X} expected=0x{1:X}" -f $actual,$expected)
     }
    }finally{
     if($frame.context_raw -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::FreeHGlobal($frame.context_raw)}
     if($frame.stack_raw -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::FreeHGlobal($frame.stack_raw)}
    }
   }
  }
 }finally{
  if(-not [SharnouNativeRtlVirtualUnwind]::FreeLibrary($module)){throw "FreeLibrary failed: Win32=$([Runtime.InteropServices.Marshal]::GetLastWin32Error())"}
  Record-Result 'Native B2 PE module unloads cleanly after all RtlVirtualUnwind probes' $true
 }

 $evidence=[pscustomobject][ordered]@{
  schema_version=1;milestone='NC.3B.4B.4';source_commit=$head;workflow_commit=$head
  platform=[string]$env:RUNNER_OS;architecture=[string]$env:PROCESSOR_ARCHITECTURE
  passed=$script:passed;failed=$script:failed;total=($script:passed+$script:failed)
  assertions=$script:assertions.ToArray()
  os_api='kernel32!RtlVirtualUnwind';api_execution=$true;handler_callback_invoked=$false
  native_dispatch_enabled=$false;cpuid_executed=$false;xgetbv_executed=$false
  handler_flags_tested=@(0,1,2,3)
  result=if($script:failed -eq 0 -and ($script:passed+$script:failed) -ge 25){'PASS_WINDOWS_RTLVIRTUALUNWIND_HANDLERDATA'}else{'FAIL_WINDOWS_RTLVIRTUALUNWIND_HANDLERDATA'}
 }
 $report=Join-Path $build 'nc3b4b4-rtlvirtualunwind-evidence.json'
 [IO.File]::WriteAllText($report,($evidence|ConvertTo-Json -Depth 24),[Text.UTF8Encoding]::new($false))
 Write-Host "NC.3B.4B.4: $($script:passed) PASS / $($script:failed) FAIL"
 if($script:failed -ne 0 -or ($script:passed+$script:failed) -lt 25){throw 'Windows RtlVirtualUnwind Handler/HandlerData qualification failed.'}
}catch{
 if($script:failed -eq 0){$script:failed=1}
 Write-Error $_
 exit 1
}
