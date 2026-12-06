[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$head=(git -C $root rev-parse HEAD).Trim().ToLowerInvariant()
if($LASTEXITCODE -ne 0 -or $head -notmatch '^[a-f0-9]{40}$'){throw 'B.5 exact source SHA is invalid.'}
foreach($expected in @($env:SHARNOU_EXACT_HEAD_SHA,$env:EXPECTED_SOURCE_SHA)){
    if(-not [string]::IsNullOrWhiteSpace($expected) -and $head -cne $expected.Trim().ToLowerInvariant()){
        throw 'B.5 checkout differs from the exact workflow head.'
    }
}
if(-not [Environment]::Is64BitOperatingSystem -or -not [Environment]::Is64BitProcess -or $env:PROCESSOR_ARCHITECTURE -cne 'AMD64'){
    throw 'B.5 requires native Windows AMD64 PowerShell.'
}

$build=Join-Path $root 'Build\NC3B\SEH4C323B4'
$dll=Join-Path $build 'SharnouSehRtlUnwindExStaging.dll'
$manifestPath=$dll+'.unwindinfo.json'
$linkPath=$dll+'.unwind-linkmap.json'
$ledgerPath=$dll+'.nc3b3a.json'
$b4SidecarPath=$dll+'.native-seh-b4-rtlunwindex-staging.json'
$b4ReportPath=Join-Path $build 'b4-rtlunwindex-staging-evidence.json'
$staticReportPath=Join-Path $build 'b5-unwind-ownership-static-evidence.json'
$finalReportPath=Join-Path $build 'b5-unwind-ownership-evidence.json'
$script:passed=0;$script:failed=0
$script:assertions=[Collections.Generic.List[object]]::new()
$script:nativeModule=[IntPtr]::Zero

function Record-Result([string]$Name,[bool]$Success,[string]$Detail=''){
    $script:assertions.Add([pscustomobject]@{
        name=$Name
        result=if($Success){'PASS'}else{'FAIL'}
        detail=$Detail
    })
    if($Success){$script:passed++;Write-Host ('PASS: '+$Name)}
    else{$script:failed++;Write-Host ('FAIL: '+$Name+' — '+$Detail)}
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
        3 {return 0x90}
        5 {return 0xA0}
        6 {return 0xA8}
        7 {return 0xB0}
        12 {return 0xD8}
        13 {return 0xE0}
        14 {return 0xE8}
        15 {return 0xF0}
        default {throw "Unsupported B.5 nonvolatile register $Register"}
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
    if($allocOps.Count -ne 1){throw "$($ManifestRecord.symbol): expected exactly one stack allocation unwind operation"}
    $allocation=[UInt64]$allocOps[0].stack_offset
    if($allocation -eq 0 -or ($allocation % 8) -ne 0){throw "$($ManifestRecord.symbol): invalid stack allocation $allocation"}
    $pushOps=@($operations|Where-Object {$_.opcode -ceq 'UWOP_PUSH_NONVOL'}|Sort-Object -Property code_offset -Descending)
    $frameRegister=[int]$ManifestRecord.frame_register
    $frameOffset=[int]$ManifestRecord.frame_offset
    if($frameRegister -ne 5 -or $frameOffset -ne 15){throw "$($ManifestRecord.symbol): unexpected frozen RBP/15 frame profile"}

    $contextBytes=0x4D0
    $contextRaw=[Runtime.InteropServices.Marshal]::AllocHGlobal($contextBytes+32)
    $context=[IntPtr]::Zero
    $stackRaw=[IntPtr]::Zero
    $stack=[IntPtr]::Zero
    try{
        $context=Align-16 $contextRaw
        $stackNeed=[UInt64]0x100+$allocation+([UInt64]$pushOps.Count*8)+8+[UInt64]0x1000
        if($stackNeed -gt [UInt32]::MaxValue){throw 'B.5 synthetic stack exceeds supported bounds'}
        $stackRaw=[Runtime.InteropServices.Marshal]::AllocHGlobal([Int32]($stackNeed+32))
        $stack=Align-16 $stackRaw
        $zero=[byte[]]::new($contextBytes)
        [Runtime.InteropServices.Marshal]::Copy($zero,0,$context,$contextBytes)

        # AMD64 CONTEXT offsets: ContextFlags=0x30; RSP=0x98; RBP=0xA0;
        # RBX=0x90; RSI=0xA8; RDI=0xB0; R12..R15=0xD8..0xF0; RIP=0xF8.
        [Runtime.InteropServices.Marshal]::WriteInt32($context,0x30,0x00100003)
        $initialRsp=[UInt64]($stack.ToInt64()+0x100)
        if(($initialRsp -band 0xF) -ne 0){throw 'B.5 synthetic body RSP is not 16-byte aligned'}
        $initialRbp=Add-Checked $initialRsp ([UInt64]($frameOffset*16)) 'RBP frame register'
        [Runtime.InteropServices.Marshal]::WriteInt64($context,0x98,[Int64]$initialRsp)
        [Runtime.InteropServices.Marshal]::WriteInt64($context,0xA0,[Int64]$initialRbp)

        $savedBase=Add-Checked $initialRsp $allocation 'saved nonvolatile stack area'
        $savedValues=[Collections.Generic.Dictionary[int,UInt64]]::new()
        for($i=0;$i -lt $pushOps.Count;$i++){
            $register=[int]$pushOps[$i].register
            $regValue=[UInt64](0x1111000000000000 + ($register*0x100 + $i + 1))
            $savedValues.Add($register,$regValue)
            $slot=Add-Checked $savedBase ([UInt64]($i*8)) 'saved register slot'
            [Runtime.InteropServices.Marshal]::WriteInt64([IntPtr]([Int64]$slot),0,[Int64]$regValue)
        }
        $returnRva=[UInt64]$ManifestRecord.function_begin_rva+[UInt64]$ManifestRecord.prologue_size+8
        $returnAddress=Add-Checked ([UInt64]$ModuleBase.ToInt64()) $returnRva 'synthetic caller return address'
        $returnSlot=Add-Checked $savedBase ([UInt64]($pushOps.Count*8)) 'synthetic return slot'
        [Runtime.InteropServices.Marshal]::WriteInt64([IntPtr]([Int64]$returnSlot),0,[Int64]$returnAddress)

        return [pscustomobject]@{
            context=$context;context_raw=$contextRaw;stack=$stack;stack_raw=$stackRaw
            rsp=$initialRsp;rbp=$initialRbp;allocation=$allocation;push_count=$pushOps.Count
            saved_values=$savedValues;expected_return=$returnAddress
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
public static class SharnouB5NativeRtlVirtualUnwind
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
    foreach($path in @($dll,$manifestPath,$linkPath,$ledgerPath,$b4SidecarPath,$b4ReportPath,$staticReportPath)){
        if(-not(Test-Path -LiteralPath $path -PathType Leaf)){throw "Required B.5/B.4 predecessor output missing: $path"}
    }
    $static=Get-Content -LiteralPath $staticReportPath -Raw|ConvertFrom-Json
    $manifest=Get-Content -LiteralPath $manifestPath -Raw|ConvertFrom-Json
    $link=Get-Content -LiteralPath $linkPath -Raw|ConvertFrom-Json
    $ledger=Get-Content -LiteralPath $ledgerPath -Raw|ConvertFrom-Json
    $b4=Get-Content -LiteralPath $b4SidecarPath -Raw|ConvertFrom-Json
    $b4Evidence=Get-Content -LiteralPath $b4ReportPath -Raw|ConvertFrom-Json
    $peSha=(Get-FileHash -LiteralPath $dll -Algorithm SHA256).Hash.ToLowerInvariant()
    if($static.source_commit -cne $head -or $static.final_pe_sha256 -cne $peSha -or $static.failed -ne 0 -or $static.mutation_test_count -lt 15){
        throw 'B.5 independent raw-PE evidence is stale or incomplete.'
    }
    if($b4Evidence.source_head_sha -cne $head -or $b4Evidence.disposition -cne 'PASS_B4_RTLUNWINDEx_STAGING_QUARANTINED' -or $b4Evidence.failed -ne 0){
        throw 'B.5 does not have a fully qualified exact-head B.4 predecessor.'
    }
    if($b4.api_invocation_enabled -or $b4.api_executed -or $b4.rtl_unwind_ex_invocation_enabled -or $b4.rtl_unwind_ex_executed){
        throw 'B.5 inherited B.4 RtlUnwindEx execution boundary is not disabled.'
    }
    Record-Result 'B.5 exact-head static verifier report is bound to the final B.4 DLL' $true
    Record-Result 'B.4 predecessor evidence remains accepted and RtlUnwindEx stays disabled' $true
    Record-Result 'B.5 mutation corpus rejected all malformed ownership/unwind fixtures' ([int]$static.mutation_test_count -ge 15) ("rejected=$($static.mutation_test_count)")

    $targetNames=@('SharnouSehCallbackHelper','SharnouSehPersonalityNonleaf')
    $records=@($manifest.records|Where-Object {$_.symbol -in $targetNames})
    if($records.Count -ne 2){throw 'B.5 requires exactly two target callback/helper unwind records.'}
    $nativeType='SharnouB5NativeRtlVirtualUnwind' -as [type]
    if($null -eq $nativeType){Add-Type -TypeDefinition $nativeSource -Language CSharp}
    $module=[SharnouB5NativeRtlVirtualUnwind]::LoadLibraryW($dll)
    if($module -eq [IntPtr]::Zero){throw "LoadLibraryW failed for B.5 DLL: Win32=$([Runtime.InteropServices.Marshal]::GetLastWin32Error())"}
    try{
        $moduleBase=[UInt64]$module.ToInt64()
        Record-Result 'Final B.4 PE maps into a native AMD64 Windows process' ([Environment]::Is64BitProcess -and $env:PROCESSOR_ARCHITECTURE -ceq 'AMD64' -and $moduleBase -ne 0) ("ImageBase=0x{0:X}" -f $moduleBase)

        foreach($record in $records){
            $mapRows=@($link.functions|Where-Object {$_.function_id -ceq $record.function_id -and $_.symbol -ceq $record.symbol})
            if($mapRows.Count -ne 1 -or [int]$record.handler_flags -ne 0 -or [int]$mapRows[0].handler_flags -ne 0){
                throw "$($record.symbol): callback/helper must have one flags-zero RUNTIME_FUNCTION entry."
            }
            $mapRow=$mapRows[0]
            $controlRva=[UInt64]$record.function_begin_rva+[UInt64]$record.prologue_size
            if($controlRva -ge [UInt64]$record.function_end_rva){throw "$($record.symbol): body ControlPc is outside function"}
            $controlPc=Add-Checked $moduleBase $controlRva 'ControlPc'
            $imageBaseOut=[UInt64]0
            $functionEntry=[SharnouB5NativeRtlVirtualUnwind]::RtlLookupFunctionEntry($controlPc,[ref]$imageBaseOut,[IntPtr]::Zero)
            if($functionEntry -eq [IntPtr]::Zero){throw "$($record.symbol): RtlLookupFunctionEntry returned null"}
            $entryBegin=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($functionEntry,0)
            $entryEnd=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($functionEntry,4)
            $entryUnwind=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($functionEntry,8)
            $expectedEntry=[UInt64]$moduleBase+[UInt64]$link.exception_directory.rva+([UInt64]$mapRow.runtime_function_index*12)
            Record-Result "Windows RtlLookupFunctionEntry finds exact $($record.symbol) .pdata row" (
                $imageBaseOut -eq $moduleBase -and $entryBegin -eq [UInt32]$record.function_begin_rva -and
                $entryEnd -eq [UInt32]$record.function_end_rva -and $entryUnwind -eq [UInt32]$mapRow.unwind_rva -and
                [UInt64]$functionEntry.ToInt64() -eq $expectedEntry
            ) ("index=$($mapRow.runtime_function_index); Begin=0x$('{0:X8}' -f $entryBegin); End=0x$('{0:X8}' -f $entryEnd); Unwind=0x$('{0:X8}' -f $entryUnwind)")

            $frame=New-UnwindContext -ModuleBase $module -ControlPcRva ([UInt32]$controlRva) -ManifestRecord $record
            try{
                $handlerData=[IntPtr]::Zero
                $establisher=[UInt64]0
                $handler=[SharnouB5NativeRtlVirtualUnwind]::RtlVirtualUnwind(
                    [UInt32]0,$moduleBase,[UInt64]$controlPc,$functionEntry,$frame.context,
                    [ref]$handlerData,[ref]$establisher,[IntPtr]::Zero
                )
                Record-Result "RtlVirtualUnwind does not return a language handler for flags-zero $($record.symbol)" (
                    $handler -eq [IntPtr]::Zero -and $handlerData -eq [IntPtr]::Zero
                )
                Record-Result "RtlVirtualUnwind computes the exact $($record.symbol) establisher frame" (
                    $establisher -eq $frame.expected_establisher
                ) ("actual=0x{0:X}; expected=0x{1:X}" -f $establisher,$frame.expected_establisher)

                $contextRsp=[UInt64][Runtime.InteropServices.Marshal]::ReadInt64($frame.context,0x98)
                $contextRip=[UInt64][Runtime.InteropServices.Marshal]::ReadInt64($frame.context,0xF8)
                $expectedRsp=$frame.rsp+$frame.allocation+([UInt64]$frame.push_count*8)+8
                Record-Result "RtlVirtualUnwind restores caller RSP/RIP for $($record.symbol)" (
                    $contextRsp -eq $expectedRsp -and $contextRip -eq $frame.expected_return
                ) ("RSP=0x{0:X}/0x{1:X}; RIP=0x{2:X}/0x{3:X}" -f $contextRsp,$expectedRsp,$contextRip,$frame.expected_return)

                foreach($register in $frame.saved_values.Keys){
                    $offset=Get-ContextRegisterOffset -Register $register
                    $actual=[UInt64][Runtime.InteropServices.Marshal]::ReadInt64($frame.context,$offset)
                    $expected=[UInt64]$frame.saved_values[$register]
                    Record-Result "RtlVirtualUnwind restores nonvolatile register $register for $($record.symbol)" (
                        $actual -eq $expected
                    ) ("actual=0x{0:X}; expected=0x{1:X}" -f $actual,$expected)
                }
            }finally{
                if($frame.context_raw -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::FreeHGlobal($frame.context_raw)}
                if($frame.stack_raw -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::FreeHGlobal($frame.stack_raw)}
            }
        }
    }finally{
        if(-not [SharnouB5NativeRtlVirtualUnwind]::FreeLibrary($module)){
            throw "FreeLibrary failed after B.5 probes: Win32=$([Runtime.InteropServices.Marshal]::GetLastWin32Error())"
        }
        Record-Result 'B.5 final PE unloads cleanly after read-only virtual-unwind probes' $true
    }

    $total=$script:passed+$script:failed
    $report=[pscustomobject][ordered]@{
        schema_id='SHARNOU.NC3B.NC3B4C322B5.UNWIND_OWNERSHIP_QUALIFICATION'
        schema_version='1.0.0'
        milestone='NC.3B.4C.3.2.2-B.5'
        repository='Sharnou/Sharnou-Compiler'
        source_commit=$head
        workflow_event=[string]$env:GITHUB_EVENT_NAME
        workflow_event_sha=[string]$env:GITHUB_SHA
        workflow_run_id=[string]$env:GITHUB_RUN_ID
        workflow_run_attempt=[string]$env:GITHUB_RUN_ATTEMPT
        source_branch=if(-not [string]::IsNullOrWhiteSpace($env:GITHUB_HEAD_REF)){$env:GITHUB_HEAD_REF}else{$env:GITHUB_REF_NAME}
        runner_os=[string]$env:RUNNER_OS
        runner_arch=[string]$env:PROCESSOR_ARCHITECTURE
        disposition=if($script:failed -eq 0){'PASS_B5_CALLBACK_HELPER_UNWIND_OWNERSHIP'}else{'FAIL_B5_CALLBACK_HELPER_UNWIND_OWNERSHIP'}
        static_report_sha256=(Get-FileHash -LiteralPath $staticReportPath -Algorithm SHA256).Hash.ToLowerInvariant()
        generated_pe_sha256=$peSha
        generated_pe_bytes=[Int64](Get-Item -LiteralPath $dll).Length
        ledger_sha256=(Get-FileHash -LiteralPath $ledgerPath -Algorithm SHA256).Hash.ToLowerInvariant()
        link_map_sha256=(Get-FileHash -LiteralPath $linkPath -Algorithm SHA256).Hash.ToLowerInvariant()
        encoder_manifest_sha256=(Get-FileHash -LiteralPath $manifestPath -Algorithm SHA256).Hash.ToLowerInvariant()
        b4_staging_sidecar_sha256=(Get-FileHash -LiteralPath $b4SidecarPath -Algorithm SHA256).Hash.ToLowerInvariant()
        verifier_sha256=[string]$static.verifier_sha256
        windows_test_sha256=(Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash.ToLowerInvariant()
        passed=$total
        failed=$script:failed
        assertions=@($script:assertions.ToArray())
        windows_api='kernel32!RtlLookupFunctionEntry+RtlVirtualUnwind'
        windows_rtl_virtual_unwind_executed=$true
        windows_handler_callback_invoked=$false
        windows_native_dispatch_enabled=$false
        synthetic_context_copy_used=$true
        borrowed_context_modified=$false
        b4_rtlunwindex_invocation_enabled=$false
        b4_rtlunwindex_executed=$false
        dispatcher_invocation_enabled=$false
        context_modified=$false
        control_transfer_performed=$false
        catch_landing_executed=$false
        cleanup_executed=$false
        exception_object_lifecycle_enabled=$false
        cpuid_executed=$false
        xgetbv_executed=$false
        mutation_test_count=[int]$static.mutation_test_count
        runtime_function_count=[int]$static.runtime_function_count
        target_function_count=2
    }
    [IO.File]::WriteAllText($finalReportPath,(($report|ConvertTo-Json -Depth 32)+[Environment]::NewLine),[Text.UTF8Encoding]::new($false))
    Write-Host ("B.5 Windows RtlVirtualUnwind qualification: {0} passed, {1} failed, {2} total." -f $script:passed,$script:failed,$total)
    if($script:failed -ne 0 -or $total -lt 10){throw 'B.5 Windows RtlVirtualUnwind qualification failed or has insufficient coverage.'}
}catch{
    Write-Error $_
    exit 1
}
