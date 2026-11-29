[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

$repoRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$abiModule=Join-Path $repoRoot 'Tools\SharnouWin64Abi.psm1'
$osUnwindModule=Join-Path $repoRoot 'Tools\SharnouWin64OsUnwind.psm1'
$compilerPath=Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$verifierPath=Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$fixturePath=Join-Path $PSScriptRoot 'RuntimeABI\Win64OsUnwindD3.sharnou'
$buildRoot=Join-Path $repoRoot 'Build\Win64OsUnwindD3'
$outputPath=Join-Path $buildRoot 'Win64OsUnwindD3.exe'

foreach($required in @($abiModule,$osUnwindModule,$compilerPath,$verifierPath,$fixturePath)){
 if(-not(Test-Path -LiteralPath $required -PathType Leaf)){throw "D.3 input is missing: $required"}
}
Import-Module -Name $abiModule -Force -ErrorAction Stop
Import-Module -Name $osUnwindModule -Force -ErrorAction Stop

$script:Passed=0
$script:Failed=0
function Assert-D3 {
 param([bool]$Condition,[string]$Name)
 if($Condition){$script:Passed++;Write-Host "PASS: $Name" -ForegroundColor Green}
 else{$script:Failed++;Write-Host "FAIL: $Name" -ForegroundColor Red}
}
function Assert-D3Rejected {
 param([scriptblock]$Action,[string]$Name)
 $rejected=$false
 try{& $Action|Out-Null}catch{$rejected=$true}
 Assert-D3 $rejected $Name
}
function New-D3Signature {
 param([object]$Manifest,[object]$Import)
 $parameters=[System.Collections.Generic.List[object]]::new()
 for($i=0;$i -lt $Import.ParameterTypes.Count;$i++){
  $typeName=[string]$Import.ParameterTypes[$i]
  $definition=$Manifest.Types.PSObject.Properties[$typeName]
  if($null -eq $definition){throw "D.3 import type is not declared: $typeName"}
  $descriptor=Get-SharnouWin64TypeDescriptor -TypeName $typeName -TypeDefinition $definition.Value
  $parameters.Add([pscustomobject]@{Ordinal=$i;Name="arg$i";CanonicalType=$descriptor.CanonicalType;TypeDescriptor=$descriptor;AbiClass=$descriptor.AbiClass;WidthBits=$descriptor.WidthBits;Signed=$descriptor.Signed})
 }
 $returnProperty=$Manifest.Types.PSObject.Properties[[string]$Import.ReturnType]
 if($null -eq $returnProperty){throw "D.3 return type is not declared: $($Import.ReturnType)"}
 $returnDescriptor=Get-SharnouWin64TypeDescriptor -TypeName ([string]$Import.ReturnType) -TypeDefinition $returnProperty.Value
 return [pscustomobject]@{Version=1;Architecture='AMD64';CallingConvention='MicrosoftX64';IsVariadic=$false;Parameters=$parameters.ToArray();ParameterCount=$parameters.Count;ReturnCanonicalType=$returnDescriptor.CanonicalType;ReturnDescriptor=$returnDescriptor}
}

try{
 $manifest=Get-SharnouWin64OsUnwindAbiManifest
 $lookup=$manifest.Imports|Where-Object Name -ceq 'RtlLookupFunctionEntry'|Select-Object -First 1
 $virtual=$manifest.Imports|Where-Object Name -ceq 'RtlVirtualUnwind'|Select-Object -First 1
 $lookupPlan=Get-SharnouWin64CallPlan -Signature (New-D3Signature -Manifest $manifest -Import $lookup) -ArgumentCount 3
 $virtualPlan=Get-SharnouWin64CallPlan -Signature (New-D3Signature -Manifest $manifest -Import $virtual) -ArgumentCount 8
 Assert-D3 ($lookupPlan.Arguments[0].Register -ceq 'RCX' -and $lookupPlan.Arguments[1].Register -ceq 'RDX' -and $lookupPlan.Arguments[2].Register -ceq 'R8') 'nested lookup retains the shared typed Win64 call planner'
 Assert-D3 (($virtual.ParameterTypes -join ',') -ceq 'DWORD,DWORD64,DWORD64,PRUNTIME_FUNCTION,PCONTEXT,PVOID_PTR,PDWORD64,PKNONVOLATILE_CONTEXT_POINTERS') 'nested virtual unwind matches the selected AMD64 SDK eight-parameter ABI'
 Assert-D3 ($virtualPlan.Arguments[4].StackOffset -eq 0x20 -and $virtualPlan.Arguments[5].StackOffset -eq 0x28 -and $virtualPlan.Arguments[6].StackOffset -eq 0x30 -and $virtualPlan.Arguments[7].StackOffset -eq 0x38 -and $virtualPlan.FrameSize -eq 0x40) 'nested virtual unwind places four stack arguments in the 64-byte outgoing frame'
 Assert-D3Rejected { Get-SharnouWin64CallPlan -Signature (New-D3Signature -Manifest $manifest -Import $virtual) -ArgumentCount 9 } 'ninth unsupported parameter is rejected'

 $compilerText=[IO.File]::ReadAllText($compilerPath,[Text.Encoding]::UTF8)
 $verifierText=[IO.File]::ReadAllText($verifierPath,[Text.Encoding]::UTF8)
 Assert-D3 ($compilerText -match 'UWOP_SAVE_NONVOL' -and $compilerText -match 'Test-FunctionRequiresD3NonvolatileUnwindSaves') 'D.3 saves nonvolatile registers in prologue and emits corresponding unwind operations'
 Assert-D3 ($verifierText.Contains('prologSize -notin @(21,73)') -and $verifierText.Contains('$expectedFrameSetOffset = if ($hasSavedNonvolatiles) { 24 } else { 4 }') -and $verifierText.Contains('$saveOffset = $displacement') -and $verifierText.Contains('$frameRegister -ne 5') -and $verifierText.Contains('24 + ($saveMachineSpecs.Count * 7)')) 'PE verifier strictly checks D.3 post-allocation RBP setup, positive save offsets and the RBP frame register'
 Assert-D3 ($compilerText -match 'UsesPostAllocationFrameBase' -and $compilerText -match 'FramePointerSetCodeOffset' -and $compilerText -match 'Rebase RBP to the lowest address of the allocated frame') 'D.3 establishes the advertised RBP frame base after allocation so saved-register offsets are positive'
 Assert-D3 ($compilerText -match 'if \(\$saveRecords.Count -gt 0\)' -and $compilerText -match '0x48, 0x81, 0xC4' -and $compilerText -match '0x5D, 0xC3') 'D.3 frame-base epilogues release the allocated stack before popping the saved RBP'
 Assert-D3 ($compilerText -match "Register='RBX'.*Number=3" -and $compilerText -match "Register='R15'.*Number=15") 'D.3 covers RBX, RSI, RDI and R12-R15 register numbers'
 Assert-D3 ($compilerText -match 'RtlVirtualUnwind' -and $compilerText -match 'expectedMainRipSlot' -and $compilerText -match 'expectedRegisterBase') 'D.3 computes independent two-frame RIP/RSP/RBP and saved-register oracles'
 Assert-D3 ($compilerText -match 'lea r10,\[rbp\+innerFrameSize\]' -and $compilerText -match 'lea r11,\[r11\+outerFrameSize\]' -and $compilerText -match 'mov rax,\[r10\+8\]' -and $compilerText -match 'mov rax,\[r11\+8\]') 'D.3 derives caller RIP/RSP/RBP from each post-allocation frame base and its exact allocation size'
 Assert-D3 ($compilerText -match 'D.3 independent live inner-frame save-slot oracle' -and $compilerText -match 'savedFrameOffset' -and $compilerText -match 'ReferenceEquals\(\$script:ActiveContext,\$innerFunction.Context\)') 'D.3 independently validates physical d3_inner save slots before OS unwind'
 Assert-D3 ($compilerText -match 'contextPointersSlot \+ 0x98' -and $compilerText -match 'IntegerContext\[16\]') 'D.3 uses the AMD64 KNONVOLATILE_CONTEXT_POINTERS integer-union RBX offset after 16 floating pointers'
 Assert-D3 ($compilerText -match 'function Emit-PrintFrameDword' -and $compilerText -match 'actualRbxPointerSlot') 'D.3 includes mismatch-only full-width ContextPointers.Rbx address diagnostics'
 Assert-D3 ([regex]::IsMatch($compilerText,'(?s)Value 271.*?Name ''RtlLookupFunctionEntry''.*?Emit-StoreRaxFrame -SlotPosition \$functionEntrySlot.*?Value 272.*?Emit-LoadRaxFrame -SlotPosition \$functionEntrySlot.*?0x48,0x85,0xC0')) 'D.3 preserves the second RtlLookupFunctionEntry result across diagnostic marker calls before null validation'
 Assert-D3 ([regex]::IsMatch($compilerText,'(?s)Value 273.*?Name ''GetModuleHandleA''.*?Emit-StoreRaxFrame -SlotPosition \$moduleHandleSlot.*?Value 274.*?Emit-LoadRaxFrame -SlotPosition \$moduleHandleSlot.*?0x48,0x3B,0x85')) 'D.3 preserves the second GetModuleHandleA result across diagnostic marker calls before image-base comparison'
 Assert-D3 ($compilerText -notmatch 'RtlAddFunctionTable|RtlInstallFunctionTableCallback') 'nested test relies on the PE static function table, not dynamic registration'

 New-Item -ItemType Directory -Path $buildRoot -Force|Out-Null
 if(Test-Path -LiteralPath $outputPath){Remove-Item -LiteralPath $outputPath -Force}
 & $compilerPath -Source $fixturePath -Output $outputPath
 if(-not(Test-Path -LiteralPath $outputPath -PathType Leaf)){throw 'Stage0 did not emit the D.3 nested-unwind executable.'}
 & $verifierPath -Path $outputPath

 $lines=@(& $outputPath 2>&1)
 $exitCode=$LASTEXITCODE
 $actual=@(($lines|ForEach-Object{[string]$_})|Where-Object{$_ -ne ''})
 $breadcrumbNames=@{
  210='capture fields validated'
  211='first RtlLookupFunctionEntry returned'
  212='entering first RtlLookupFunctionEntry'
  216='entering first GetModuleHandleA image lookup'
  217='captured RBP matches live D.3 frame'
  218='D.3 captured CONTEXT normalized to controlled PC and live RSP'
  213='GetModuleHandleA returned during first image validation'
  214='first image identity comparison passed'
  215='entering first runtime-function metadata validation'
  220='first lookup and runtime metadata validated'
  225='all seven live d3_inner physical save slots match outer sentinels'
  230='entering first RtlVirtualUnwind'
  240='first RtlVirtualUnwind returned'
  250='first frame RIP/RSP/RBP and EstablisherFrame validated'
  251='actual ContextPointers.Rbx low DWORD follows'
  252='actual ContextPointers.Rbx high DWORD follows'
  253='expected inner RBX save-slot low DWORD follows'
  254='expected inner RBX save-slot high DWORD follows'
  255='OS ContextPointers.Rbx independently identifies the inner RBX save slot'
  260='outer seven nonvolatile sentinels validated'
  270='original caller save-slot oracle captured'
  271='immediately before second RtlLookupFunctionEntry'
  272='second RtlLookupFunctionEntry returned'
  273='immediately before second GetModuleHandleA'
  274='second GetModuleHandleA returned'
  275='second image identity comparison passed'
  280='second lookup and runtime metadata validated'
  290='entering second RtlVirtualUnwind'
  300='second RtlVirtualUnwind returned'
  310='second frame RIP/RSP/RBP and EstablisherFrame validated'
  320='final caller RBX check'
  321='final caller RSI check'
  322='final caller RDI check'
  323='final caller R12 check'
  324='final caller R13 check'
  325='final caller R14 check'
  326='final caller R15 check'
 }
 $observedBreadcrumbs=@()
 $contextPointerDiagnostics=@{}
 $pendingPointerDiagnostic=$null
 $resultValueList=[System.Collections.Generic.List[string]]::new()
 $pointerDiagnosticNames=@{
  251='ActualRbxPointerLow'
  252='ActualRbxPointerHigh'
  253='ExpectedRbxPointerLow'
  254='ExpectedRbxPointerHigh'
 }
 foreach($line in $actual){
  $number=0
  if([int]::TryParse([string]$line,[ref]$number)){
   if($breadcrumbNames.ContainsKey($number)){
    $observedBreadcrumbs+= $number
    if($pointerDiagnosticNames.ContainsKey($number)){$pendingPointerDiagnostic=$pointerDiagnosticNames[$number]}
   }elseif($null -ne $pendingPointerDiagnostic){
    $contextPointerDiagnostics[$pendingPointerDiagnostic]=$number
    $pendingPointerDiagnostic=$null
   }else{
    $resultValueList.Add([string]$number)
   }
  }elseif($null -ne $pendingPointerDiagnostic){
   throw "D.3 pointer diagnostic '$pendingPointerDiagnostic' was not followed by a numeric DWORD."
  }else{
   $resultValueList.Add([string]$line)
  }
 }
 if($contextPointerDiagnostics.Count -eq 4){
  $actualLow=[UInt64][BitConverter]::ToUInt32([BitConverter]::GetBytes([int32]$contextPointerDiagnostics.ActualRbxPointerLow),0)
  $actualHigh=[UInt64][BitConverter]::ToUInt32([BitConverter]::GetBytes([int32]$contextPointerDiagnostics.ActualRbxPointerHigh),0)
  $expectedLow=[UInt64][BitConverter]::ToUInt32([BitConverter]::GetBytes([int32]$contextPointerDiagnostics.ExpectedRbxPointerLow),0)
  $expectedHigh=[UInt64][BitConverter]::ToUInt32([BitConverter]::GetBytes([int32]$contextPointerDiagnostics.ExpectedRbxPointerHigh),0)
  $actualRbxPointer=($actualHigh * [UInt64]4294967296) + $actualLow
  $expectedRbxPointer=($expectedHigh * [UInt64]4294967296) + $expectedLow
  Write-Host ("D.3 ContextPointers.Rbx mismatch: actual=0x{0:X16}, expected-inner-save-slot=0x{1:X16}" -f $actualRbxPointer,$expectedRbxPointer) -ForegroundColor Yellow
 }
 if($observedBreadcrumbs.Count -gt 0){
  $lastBreadcrumb=[int]$observedBreadcrumbs[-1]
  Write-Host ("D.3 last completed runtime breadcrumb: {0} ({1}); trace=[{2}]" -f $lastBreadcrumb,$breadcrumbNames[$lastBreadcrumb],($observedBreadcrumbs -join ','))
 }else{
  Write-Host 'D.3 produced no runtime breadcrumbs before termination.' -ForegroundColor Yellow
 }
 if($exitCode -ne 0){throw "D.3 executable exited with code $exitCode. Output=[$($actual -join ',')]."}
 $resultValues=@($resultValueList.ToArray())
 $phase=0
 if(($resultValues.Count -eq 1) -and [int]::TryParse([string]$resultValues[0],[ref]$phase) -and $phase -ne 1){
  $phaseNames=@{
   10='CONTEXT capture and initial field validation'
   20='first RtlLookupFunctionEntry did not return a function entry'
   21='first function-entry image identity check'
   22='first bounded RUNTIME_FUNCTION or UNWIND_INFO validation'
   30='first runtime-function validation completed; failure before the first unwind call'
   40='first RtlVirtualUnwind call returned an unexpected handler result'
   50='first unwind live RSP or EstablisherFrame'
   51='first recovered inner-to-outer RIP/RSP/RBP oracle'
   59='OS ContextPointers.Rbx does not identify the independently planned inner RBX save slot'
   60='first unwind RBX restoration'
   61='first unwind RSI restoration'
   62='first unwind RDI restoration'
   63='first unwind R12 restoration'
   64='first unwind R13 restoration'
   65='first unwind R14 restoration'
   66='first unwind R15 restoration'
   70='second RtlLookupFunctionEntry did not return a function entry'
   71='second function-entry image identity check'
   72='second bounded RUNTIME_FUNCTION or UNWIND_INFO validation'
   80='second runtime-function validation completed; failure during second-frame setup'
   90='second RtlVirtualUnwind call returned an unexpected handler result'
   100='second unwind live RSP or EstablisherFrame'
   101='second recovered outer-to-entry RIP/RSP/RBP oracle'
   110='final caller RBX restoration'
   111='final caller RSI restoration'
   112='final caller RDI restoration'
   113='final caller R12 restoration'
   114='final caller R13 restoration'
   115='final caller R14 restoration'
   116='final caller R15 restoration'
   120='CONTEXT guard/canary validation'
   130='live d3_inner RBX save slot does not contain the outer RBX sentinel'
   131='live d3_inner RSI save slot does not contain the outer RSI sentinel'
   132='live d3_inner RDI save slot does not contain the outer RDI sentinel'
   133='live d3_inner R12 save slot does not contain the outer R12 sentinel'
   134='live d3_inner R13 save slot does not contain the outer R13 sentinel'
   135='live d3_inner R14 save slot does not contain the outer R14 sentinel'
   136='live d3_inner R15 save slot does not contain the outer R15 sentinel'
  }
  $description=if($phaseNames.ContainsKey($phase)){$phaseNames[$phase]}else{'unmapped D.3 failure point'}
  Write-Host ("D.3 runtime failure phase: {0} ({1})" -f $phase,$description) -ForegroundColor Yellow
 }elseif($resultValues.Count -gt 0){
  Write-Host ("D.3 non-diagnostic result values: [{0}]" -f ($resultValues -join ','))
 }
 Assert-D3 ($resultValues.Count -eq 1 -and $resultValues[0] -ceq '1') 'real Windows unwinder recovers inner-to-outer and outer-to-entry contexts, restoring all seven nonvolatile GPRs'

 Write-Host ''
 Write-Host ("H.4.0-D.3 nested OS unwind and nonvolatile restoration: {0} passed, {1} failed, {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
 if($script:Failed -ne 0){exit 1}
}
catch{
 Write-Host "H.4.0-D.3: FAIL - $($_.Exception.Message)" -ForegroundColor Red
 throw
}
