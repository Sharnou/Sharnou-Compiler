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
 Assert-D3 ($compilerText -match 'UWOP_SAVE_NONVOL' -and $compilerText -match 'Test-FunctionRequiresD3NonvolatileUnwindSaves') 'D.3 saves nonvolatile registers in prologue and emits corresponding unwind operations'
 Assert-D3 ($compilerText -match "Register='RBX'.*Number=3" -and $compilerText -match "Register='R15'.*Number=15") 'D.3 covers RBX, RSI, RDI and R12-R15 register numbers'
 Assert-D3 ($compilerText -match 'RtlVirtualUnwind' -and $compilerText -match 'expectedMainRipSlot' -and $compilerText -match 'expectedRegisterBase') 'D.3 computes independent two-frame RIP/RSP/RBP and saved-register oracles'
 Assert-D3 ($compilerText -notmatch 'RtlAddFunctionTable|RtlInstallFunctionTableCallback') 'nested test relies on the PE static function table, not dynamic registration'

 New-Item -ItemType Directory -Path $buildRoot -Force|Out-Null
 if(Test-Path -LiteralPath $outputPath){Remove-Item -LiteralPath $outputPath -Force}
 & $compilerPath -Source $fixturePath -Output $outputPath
 if(-not(Test-Path -LiteralPath $outputPath -PathType Leaf)){throw 'Stage0 did not emit the D.3 nested-unwind executable.'}
 & $verifierPath -Path $outputPath

 $lines=@(& $outputPath 2>&1)
 $exitCode=$LASTEXITCODE
 $actual=@(($lines|ForEach-Object{[string]$_})|Where-Object{$_ -ne ''})
 if($exitCode -ne 0){throw "D.3 executable exited with code $exitCode. Output=[$($actual -join ',')]."}
 if($actual.Count -eq 1 -and $actual[0] -match '^\d+

 Write-Host ''
 Write-Host ("H.4.0-D.3 nested OS unwind and nonvolatile restoration: {0} passed, {1} failed, {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
 if($script:Failed -ne 0){exit 1}
}
catch{
 Write-Host "H.4.0-D.3: FAIL - $($_.Exception.Message)" -ForegroundColor Red
 throw
}
 -and $actual[0] -cne '1'){
  $phase=[int]$actual[0]
  $phaseNames=@{
   10='CONTEXT capture and initial field validation'
   20='first RtlLookupFunctionEntry did not return a function entry'
   21='first function-entry image identity check'
   22='first bounded RUNTIME_FUNCTION or UNWIND_INFO validation'
   30='first runtime-function validation completed; failure before the first unwind call'
   40='first RtlVirtualUnwind call'
   50='first unwind return, live RSP or EstablisherFrame'
   51='first recovered inner-to-outer RIP/RSP/RBP oracle'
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
   90='second RtlVirtualUnwind call'
   100='second unwind return, live RSP or EstablisherFrame'
   101='second recovered outer-to-entry RIP/RSP/RBP oracle'
   110='final caller RBX restoration'
   111='final caller RSI restoration'
   112='final caller RDI restoration'
   113='final caller R12 restoration'
   114='final caller R13 restoration'
   115='final caller R14 restoration'
   116='final caller R15 restoration'
   120='CONTEXT guard/canary validation'
  }
  $description=if($phaseNames.ContainsKey($phase)){$phaseNames[$phase]}else{'unmapped D.3 failure point'}
  Write-Host ("D.3 runtime failure phase: {0} ({1})" -f $phase,$description) -ForegroundColor Yellow
 }else{
  Write-Host ("D.3 runtime output: [{0}]" -f ($actual -join ',')) -ForegroundColor Yellow
 }
 Assert-D3 ($actual.Count -eq 1 -and $actual[0] -ceq '1') 'real Windows unwinder recovers inner-to-outer and outer-to-entry contexts, restoring all seven nonvolatile GPRs'

 Write-Host ''
 Write-Host ("H.4.0-D.3 nested OS unwind and nonvolatile restoration: {0} passed, {1} failed, {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
 if($script:Failed -ne 0){exit 1}
}
catch{
 Write-Host "H.4.0-D.3: FAIL - $($_.Exception.Message)" -ForegroundColor Red
 throw
}
