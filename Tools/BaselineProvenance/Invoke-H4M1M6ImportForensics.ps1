[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$ArchivePath,
    [Parameter(Mandatory=$true)][string]$OutputDirectory
)
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

function Get-FxSha256 {
    param([string]$Path)
    $s=[IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    $h=[Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($h.ComputeHash($s))).Replace('-','').ToLowerInvariant() }
    finally { $h.Dispose(); $s.Dispose() }
}
function Write-FxJson {
    param([string]$Path,[object]$Value)
    [IO.File]::WriteAllText($Path,(ConvertTo-Json -InputObject $Value -Depth 32),([Text.UTF8Encoding]::new($false)))
}
function Read-FxU16 {
    param([byte[]]$B,[long]$O)
    if($O -lt 0 -or $O -gt ($B.LongLength-2)){throw ('U16 out of bounds at '+$O)}
    return [uint16]([uint32]$B[[int]$O] -bor (([uint32]$B[[int]($O+1)]) -shl 8))
}
function Read-FxU32 {
    param([byte[]]$B,[long]$O)
    if($O -lt 0 -or $O -gt ($B.LongLength-4)){throw ('U32 out of bounds at '+$O)}
    return [uint32]([uint64]$B[[int]$O] -bor (([uint64]$B[[int]($O+1)]) -shl 8) -bor (([uint64]$B[[int]($O+2)]) -shl 16) -bor (([uint64]$B[[int]($O+3)]) -shl 24))
}
function Get-FxHex {
    param([byte[]]$B,[long]$O,[int]$N)
    if($O -lt 0 -or $N -lt 0 -or $O -gt ($B.LongLength-$N)){throw 'Hex range out of bounds.'}
    $a=New-Object 'System.Collections.Generic.List[string]'
    for($i=0;$i -lt $N;$i++){$a.Add(('{0:x2}' -f $B[[int]($O+$i)]))}
    return ($a -join '')
}
function Get-FxRvaMapping {
    param([long]$Rva,[long]$Length,[long]$Headers,[object[]]$Sections,[long]$FileLength)
    if($Rva -lt 0 -or $Length -lt 0 -or $Rva -gt 4294967295 -or ($Rva+$Length) -gt 4294967296){
        return [pscustomobject]@{valid=$false;file_offset=$null;section=$null;error='RVA_RANGE_INVALID_OR_OVERFLOW'}
    }
    if($Rva -lt $Headers){
        if(($Rva+$Length) -le $Headers -and ($Rva+$Length) -le $FileLength){return [pscustomobject]@{valid=$true;file_offset=$Rva;section='HEADERS';error=$null}}
        return [pscustomobject]@{valid=$false;file_offset=$null;section='HEADERS';error='HEADER_RANGE_NOT_FILE_BACKED'}
    }
    foreach($s in $Sections){
        $start=[long]$s.virtual_address
        $extent=[long][Math]::Max([long]$s.virtual_size,[long]$s.raw_size)
        if($Rva -ge $start -and $Rva -lt ($start+$extent)){
            $delta=$Rva-$start
            if(($delta+$Length) -gt [long]$s.raw_size){return [pscustomobject]@{valid=$false;file_offset=$null;section=$s.name;error='RVA_RANGE_NOT_BACKED_BY_RAW_BYTES'}}
            $off=[long]$s.raw_pointer+$delta
            if($off -lt 0 -or ($off+$Length) -gt $FileLength){return [pscustomobject]@{valid=$false;file_offset=$null;section=$s.name;error='MAPPED_FILE_RANGE_OUT_OF_BOUNDS'}}
            return [pscustomobject]@{valid=$true;file_offset=$off;section=$s.name;error=$null}
        }
    }
    return [pscustomobject]@{valid=$false;file_offset=$null;section=$null;error='RVA_NOT_MAPPED'}
}
function Read-FxAsciiZAtRva {
    param([byte[]]$B,[long]$Rva,[long]$Headers,[object[]]$Sections,[int]$Limit=260)
    $m=Get-FxRvaMapping -Rva $Rva -Length 1 -Headers $Headers -Sections $Sections -FileLength $B.LongLength
    if(-not $m.valid){return [pscustomobject]@{value=$null;file_offset=$null;error=$m.error}}
    $available=$Limit
    if($m.section -eq 'HEADERS'){$available=[int][Math]::Min($available,$Headers-$Rva)}
    else{$s=@($Sections|Where-Object{$_.name -ceq $m.section})[0];$available=[int][Math]::Min($available,[long]$s.raw_size-($Rva-[long]$s.virtual_address))}
    $available=[int][Math]::Min($available,$B.LongLength-[long]$m.file_offset)
    $chars=New-Object 'System.Collections.Generic.List[byte]'
    for($i=0;$i -lt $available;$i++){
        $v=$B[[int]($m.file_offset+$i)]
        if($v -eq 0){return [pscustomobject]@{value=[Text.Encoding]::ASCII.GetString($chars.ToArray());file_offset=$m.file_offset;error=$null}}
        if($v -lt 32 -or $v -gt 126){return [pscustomobject]@{value=$null;file_offset=$m.file_offset;error='NON_PRINTABLE_OR_NON_ASCII_BYTE'}}
        $chars.Add($v)
    }
    return [pscustomobject]@{value=$null;file_offset=$m.file_offset;error='NO_NUL_WITHIN_STRING_BOUND'}
}
function Read-FxThunkTable {
    param([byte[]]$B,[long]$Rva,[long]$Headers,[object[]]$Sections,[int]$Limit=256)
    $entries=New-Object 'System.Collections.Generic.List[object]'
    $terminated=$false;$errorText=$null
    $ordinalFloor=[UInt64]::Parse('9223372036854775808')
    for($i=0;$i -lt $Limit;$i++){
        $r=$Rva+([long]$i*8)
        $m=Get-FxRvaMapping -Rva $r -Length 8 -Headers $Headers -Sections $Sections -FileLength $B.LongLength
        if(-not $m.valid){$errorText=$m.error;break}
        $v=[BitConverter]::ToUInt64($B,[int]$m.file_offset)
        $entries.Add([pscustomobject]@{index=$i;rva=('0x{0:x8}' -f $r);file_offset=('0x{0:x}' -f $m.file_offset);value=('0x{0:x16}' -f $v);raw_hex=Get-FxHex -B $B -O $m.file_offset -N 8;ordinal=($v -ge $ordinalFloor)})
        if($v -eq 0){$terminated=$true;break}
    }
    if(-not $terminated -and $null -eq $errorText){$errorText='THUNK_SCAN_LIMIT_REACHED_WITHOUT_ZERO'}
    return [pscustomobject]@{table_rva=('0x{0:x8}' -f $Rva);entries=@($entries.ToArray());terminated=$terminated;error=$errorText;maximum_entries=$Limit}
}
function Get-FxPeForensics {
    param([string]$Path)
    $b=[IO.File]::ReadAllBytes($Path)
    if($b.LongLength -lt 256 -or $b.LongLength -gt 268435456){throw 'Image size outside 256-byte to 256-MiB parser bound.'}
    if((Read-FxU16 -B $b -O 0) -ne 0x5a4d){throw 'DOS MZ signature absent.'}
    $pe=[long](Read-FxU32 -B $b -O 0x3c)
    if($pe -lt 64 -or ($pe+24) -gt $b.LongLength){throw 'e_lfanew outside image bounds.'}
    if((Read-FxU32 -B $b -O $pe) -ne 0x4550){throw 'PE signature absent at e_lfanew.'}
    $coff=$pe+4
    $machine=Read-FxU16 -B $b -O $coff
    $count=Read-FxU16 -B $b -O ($coff+2)
    $stamp=Read-FxU32 -B $b -O ($coff+4)
    $optSize=Read-FxU16 -B $b -O ($coff+16)
    if($count -lt 1 -or $count -gt 96){throw 'COFF section count outside 1..96.'}
    $opt=$coff+20
    if(($opt+$optSize) -gt $b.LongLength -or $optSize -lt 112){throw 'Optional header truncated or too small.'}
    $magic=Read-FxU16 -B $b -O $opt
    if($magic -ne 0x20b -or $machine -ne 0x8664){throw ('Expected AMD64 PE32+; machine=0x{0:x4}, magic=0x{1:x4}.' -f $machine,$magic)}
    $imageBase=[BitConverter]::ToUInt64($b,[int]($opt+24))
    $sizeImage=Read-FxU32 -B $b -O ($opt+56)
    $sizeHeaders=Read-FxU32 -B $b -O ($opt+60)
    $numDirs=Read-FxU32 -B $b -O ($opt+108)
    $dirOff=$opt+112
    $slots=[int][Math]::Min(16,[Math]::Floor(($optSize-112)/8))
    $dirErr=$null
    if($numDirs -gt $slots){$dirCount=$slots;$dirErr='NumberOfRvaAndSizes exceeds available optional-header slots.'}
    else{$dirCount=[int]$numDirs}
    $secOff=$opt+$optSize
    if(($secOff+([long]$count*40)) -gt $b.LongLength){throw 'Section table truncated.'}
    $sections=New-Object 'System.Collections.Generic.List[object]'
    for($i=0;$i -lt $count;$i++){
        $o=$secOff+([long]$i*40);$nb=New-Object byte[] 8;[Array]::Copy($b,[int]$o,$nb,0,8)
        $sections.Add([pscustomobject]@{
            index=$i;name=[Text.Encoding]::ASCII.GetString($nb).Trim([char]0)
            virtual_size=[long](Read-FxU32 -B $b -O ($o+8))
            virtual_address=[long](Read-FxU32 -B $b -O ($o+12))
            raw_size=[long](Read-FxU32 -B $b -O ($o+16))
            raw_pointer=[long](Read-FxU32 -B $b -O ($o+20))
            characteristics=('0x{0:x8}' -f (Read-FxU32 -B $b -O ($o+36)))
        })
    }
    $sa=@($sections.ToArray())
    $names=@('EXPORT','IMPORT','RESOURCE','EXCEPTION','SECURITY','BASERELOC','DEBUG','ARCHITECTURE','GLOBALPTR','TLS','LOAD_CONFIG','BOUND_IMPORT','IAT','DELAY_IMPORT','COM_DESCRIPTOR','RESERVED')
    $dirs=New-Object 'System.Collections.Generic.List[object]'
    for($i=0;$i -lt $dirCount;$i++){
        $o=$dirOff+([long]$i*8);$r=[long](Read-FxU32 -B $b -O $o);$sz=[long](Read-FxU32 -B $b -O ($o+4))
        $mapping=$null
        if($r -ne 0 -and $sz -gt 0){$mapping=Get-FxRvaMapping -Rva $r -Length 1 -Headers $sizeHeaders -Sections $sa -FileLength $b.LongLength}
        $dirs.Add([pscustomobject]@{index=$i;name=$names[$i];rva=('0x{0:x8}' -f $r);size=$sz;file_mapping=$mapping})
    }
    $imp=$null;$iat=$null
    if($dirCount -gt 1){$imp=$dirs[1]}
    if($dirCount -gt 12){$iat=$dirs[12]}
    $overlap=[ordered]@{overlaps=$false;rva_start=$null;rva_end_exclusive=$null;byte_count=0;import_rva=$null;import_size=0;iat_rva=$null;iat_size=0;import_file_offset=$null;iat_file_offset=$null}
    if($null -ne $imp -and $null -ne $iat){
        $ir=[long]([Convert]::ToUInt64($imp.rva.Substring(2),16));$is=[long]$imp.size
        $tr=[long]([Convert]::ToUInt64($iat.rva.Substring(2),16));$ts=[long]$iat.size
        $st=[Math]::Max($ir,$tr);$en=[Math]::Min(($ir+$is),($tr+$ts))
        $overlap.import_rva=$imp.rva;$overlap.import_size=$is;$overlap.iat_rva=$iat.rva;$overlap.iat_size=$ts
        if($en -gt $st){$overlap.overlaps=$true;$overlap.rva_start=('0x{0:x8}' -f $st);$overlap.rva_end_exclusive=('0x{0:x8}' -f $en);$overlap.byte_count=[long]($en-$st)}
        $mi=Get-FxRvaMapping -Rva $ir -Length 1 -Headers $sizeHeaders -Sections $sa -FileLength $b.LongLength
        $mt=Get-FxRvaMapping -Rva $tr -Length 1 -Headers $sizeHeaders -Sections $sa -FileLength $b.LongLength
        if($mi.valid){$overlap.import_file_offset=('0x{0:x}' -f $mi.file_offset)}
        if($mt.valid){$overlap.iat_file_offset=('0x{0:x}' -f $mt.file_offset)}
    }

    $descs=New-Object 'System.Collections.Generic.List[object]'
    $term=$false;$scanError=$null;$scanLimit=0
    if($null -ne $imp -and $imp.size -gt 0){
        if(($imp.size%20) -ne 0){$scanError='IMPORT_DIRECTORY_SIZE_NOT_MULTIPLE_OF_20'}
        $scanLimit=[int][Math]::Min(4096,[Math]::Floor([double]$imp.size/20))
        $ir=[long]([Convert]::ToUInt64($imp.rva.Substring(2),16))
        for($i=0;$i -lt $scanLimit;$i++){
            $dr=$ir+([long]$i*20);$m=Get-FxRvaMapping -Rva $dr -Length 20 -Headers $sizeHeaders -Sections $sa -FileLength $b.LongLength
            if(-not $m.valid){$scanError=$m.error;$descs.Add([pscustomobject]@{index=$i;rva=('0x{0:x8}' -f $dr);file_offset=$null;mapping_error=$m.error});break}
            $f=@();for($j=0;$j -lt 5;$j++){$f += [long](Read-FxU32 -B $b -O ($m.file_offset+([long]$j*4)))}
            $zero=$true;foreach($v in $f){if($v -ne 0){$zero=$false;break}}
            $dll=$null;$dllErr=$null
            if($f[3] -ne 0){$d=Read-FxAsciiZAtRva -B $b -Rva $f[3] -Headers $sizeHeaders -Sections $sa;$dll=$d.value;$dllErr=$d.error}
            $descs.Add([pscustomobject]@{
                index=$i;rva=('0x{0:x8}' -f $dr);file_offset=('0x{0:x}' -f $m.file_offset)
                raw_hex=Get-FxHex -B $b -O $m.file_offset -N 20
                OriginalFirstThunk=$f[0];TimeDateStamp=$f[1];ForwarderChain=$f[2];Name=$f[3];FirstThunk=$f[4]
                field_hex=[ordered]@{
                    OriginalFirstThunk=Get-FxHex -B $b -O $m.file_offset -N 4
                    TimeDateStamp=Get-FxHex -B $b -O ($m.file_offset+4) -N 4
                    ForwarderChain=Get-FxHex -B $b -O ($m.file_offset+8) -N 4
                    Name=Get-FxHex -B $b -O ($m.file_offset+12) -N 4
                    FirstThunk=Get-FxHex -B $b -O ($m.file_offset+16) -N 4
                }
                all_zero=[bool]$zero;name_rva_zero=([bool]($f[3] -eq 0));first_thunk_zero=([bool]($f[4] -eq 0))
                dll_name=$dll;dll_name_error=$dllErr
            })
            if($zero){$term=$true;break}
        }
    }else{$scanError='IMPORT_DIRECTORY_ABSENT_OR_EMPTY'}

    $thunks=New-Object 'System.Collections.Generic.List[object]'
    foreach($d in $descs){
        if($d.PSObject.Properties.Name -contains 'OriginalFirstThunk' -and $d.OriginalFirstThunk -ne 0){
            $thunks.Add([pscustomobject]@{descriptor_index=$d.index;role='ORIGINAL_FIRST_THUNK_LOOKUP';table=(Read-FxThunkTable -B $b -Rva $d.OriginalFirstThunk -Headers $sizeHeaders -Sections $sa)})
        }
        if($d.PSObject.Properties.Name -contains 'FirstThunk' -and $d.FirstThunk -ne 0){
            $thunks.Add([pscustomobject]@{descriptor_index=$d.index;role='FIRST_THUNK_IAT';table=(Read-FxThunkTable -B $b -Rva $d.FirstThunk -Headers $sizeHeaders -Sections $sa)})
        }
    }
    return [pscustomobject]@{
        schema_version=1;parser='H4-E3.1 bounded byte-level PE32+ parser';image_bytes=$b.LongLength;image_sha256=Get-FxSha256 -Path $Path
        dos_header=[ordered]@{signature='MZ';e_lfanew=('0x{0:x}' -f $pe)}
        pe_header=[ordered]@{machine=('0x{0:x4}' -f $machine);section_count=$count;timestamp=('0x{0:x8}' -f $stamp);optional_magic=('0x{0:x4}' -f $magic);image_base=('0x{0:x16}' -f $imageBase);size_of_image=$sizeImage;size_of_headers=$sizeHeaders;NumberOfRvaAndSizes=$numDirs;available_directory_slots=$slots;directory_count_error=$dirErr}
        sections=$sa;data_directories=@($dirs.ToArray());import_iat_intersection=$overlap
        import_descriptors=[ordered]@{
            structure='IMAGE_IMPORT_DESCRIPTOR: five observed DWORD fields in declared table order'
            declared_size=if($null -ne $imp){[long]$imp.size}else{0}
            scanned_slots=$scanLimit;records=@($descs.ToArray());all_zero_terminator_found=$term;scan_error=$scanError
            nonzero_fields_in_incomplete_descriptors=@($descs|Where-Object{($_.PSObject.Properties.Name -contains 'Name') -and ($_.Name -eq 0 -or $_.FirstThunk -eq 0)}|ForEach-Object{[pscustomobject]@{index=$_.index;name_rva_zero=($_.Name -eq 0);first_thunk_zero=($_.FirstThunk -eq 0)}})
        }
        thunk_tables=@($thunks.ToArray());root_cause_status='UNIDENTIFIED_PENDING_INDEPENDENT_REVIEW'
    }
}
function Invoke-FxPowerShell {
    param([string]$ScriptPath,[string]$WorkingDirectory,[string[]]$Arguments,[int]$TimeoutSeconds)
    $exe=Join-Path $PSHOME 'powershell.exe'
    $args=@('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File','"'+$ScriptPath+'"')
    foreach($a in $Arguments){$args += '"'+([string]$a).Replace('"','\"')+'"'}
    $p=New-Object System.Diagnostics.Process
    $p.StartInfo=New-Object System.Diagnostics.ProcessStartInfo
    $p.StartInfo.FileName=$exe;$p.StartInfo.Arguments=$args -join ' ';$p.StartInfo.WorkingDirectory=$WorkingDirectory
    $p.StartInfo.UseShellExecute=$false;$p.StartInfo.CreateNoWindow=$true;$p.StartInfo.RedirectStandardOutput=$true;$p.StartInfo.RedirectStandardError=$true
    if(-not $p.Start()){throw 'Could not start diagnostic compiler process.'}
    $outTask=$p.StandardOutput.ReadToEndAsync();$errTask=$p.StandardError.ReadToEndAsync()
    $done=$p.WaitForExit($TimeoutSeconds*1000)
    if(-not $done){$tk=Join-Path $env:SystemRoot 'System32\taskkill.exe';if(Test-Path -LiteralPath $tk){try{& $tk /PID $p.Id /T /F 2>&1|Out-Null}catch{}};try{if(-not $p.HasExited){$p.Kill()}}catch{};$p.WaitForExit()}
    $out=$outTask.Result;$err=$errTask.Result;$code=if($done){[int]$p.ExitCode}else{-1};$p.Dispose()
    return [pscustomobject]@{timed_out=(-not $done);exit_code=$code;stdout=$out;stderr=$err}
}

$repoRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$archiveFull=$null;$outputFull=$null;$workRoot=$null;$outputCreated=$false
$stage='PREFLIGHT';$archiveHashBefore=$null;$compilerHash=$null;$verifierHash=$null;$helloHash=$null;$diagnosticHash=$null;$rejectedHash=$null;$patchCount=0;$process=$null
try{
    if($PSVersionTable.PSVersion.Major -ne 5 -or $PSVersionTable.PSVersion.Minor -ne 1){throw 'Requires Windows PowerShell 5.1.'}
    if(-not [Environment]::Is64BitProcess -or -not [Environment]::Is64BitOperatingSystem){throw 'Requires 64-bit PowerShell on 64-bit Windows.'}
    if([string]::IsNullOrWhiteSpace($env:RUNNER_TEMP) -or -not (Test-Path -LiteralPath $env:RUNNER_TEMP -PathType Container)){throw 'RUNNER_TEMP is not a valid Actions temp root.'}
    $branch=[string]$env:GITHUB_REF_NAME;$commit=[string]$env:GITHUB_SHA
    if($commit -notmatch '^[0-9a-f]{40}$'){throw 'GITHUB_SHA is missing or malformed.'}
    $head=(& git -C $repoRoot rev-parse HEAD 2>&1|Out-String).Trim()
    if($LASTEXITCODE -ne 0 -or $head -cne $commit){throw 'Checkout HEAD does not equal workflow GITHUB_SHA.'}

    $e2Root=Join-Path $repoRoot 'Build\H4.0-E2-Evidence'
    $e2Path=Join-Path $e2Root 'windows-real-archive-run-manifest.v1.json'
    if(-not(Test-Path -LiteralPath $e2Path -PathType Leaf)){throw 'Same-run E.2 manifest missing.'}
    $e2=Get-Content -LiteralPath $e2Path -Raw|ConvertFrom-Json
    if([string]$e2.milestone -cne 'H.4.0-E.2' -or [string]$e2.disposition -cne 'WINDOWS_REAL_ARCHIVE_AUDIT_PASS'){throw 'Same-run E.2 result is not PASS.'}
    if([string]$e2.branch -cne $branch -or [string]$e2.commit -cne $commit -or [string]$e2.workflow_run_id -cne [string]$env:GITHUB_RUN_ID){throw 'E.2 manifest does not bind to this branch, commit and workflow run.'}
    if([string]$e2.inputs.m1_m6_sha256 -cne '0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164'){throw 'E.2 original archive SHA pin mismatch.'}
    if([long]$e2.evidence_package.bytes -ne 1639853 -or [string]$e2.evidence_package.sha256 -cne '6e9e7e496e2ac718234c6688108a1534f8828098e6517d546817ad0d638f6be6'){throw 'E.2 outer package identity mismatch.'}
    foreach($name in @('archive_audit_module','real_archive_runner','evidence_intake_runner')){
        $p=switch($name){'archive_audit_module'{Join-Path $repoRoot 'Tools\BaselineProvenance\SharnouBaselineArchiveAudit.psm1'} 'real_archive_runner'{Join-Path $repoRoot 'Tools\BaselineProvenance\Run-H4BaselineProvenance.ps1'} 'evidence_intake_runner'{Join-Path $repoRoot 'Tools\BaselineProvenance\Invoke-H4EvidencePackage.ps1'}}
        if(-not(Test-Path -LiteralPath $p -PathType Leaf) -or (Get-FxSha256 -Path $p) -cne [string]$e2.tool_sha256.$name){throw ('Same-run E.2 tool hash mismatch: '+$name)}
    }
    foreach($o in $e2.outputs_sha256.PSObject.Properties){
        $p=Join-Path (Join-Path $e2Root 'Windows-Archive-Audit') ([string]$o.Name)
        if(-not(Test-Path -LiteralPath $p -PathType Leaf)){$p=Join-Path $e2Root ([string]$o.Name)}
        if(-not(Test-Path -LiteralPath $p -PathType Leaf) -or (Get-FxSha256 -Path $p) -cne ([string]$o.Value).ToLowerInvariant()){throw ('Same-run E.2 output hash mismatch: '+$o.Name)}
    }
    $archiveFull=[IO.Path]::GetFullPath($ArchivePath)
    $tempPrefix=[IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\')+'\'
    if(-not $archiveFull.StartsWith($tempPrefix,[StringComparison]::OrdinalIgnoreCase)){throw 'Archive is outside this run RUNNER_TEMP.'}
    $ai=Get-Item -LiteralPath $archiveFull -Force
    if(($ai.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or $ai.Length -ne 95939){throw 'Original archive is not a regular 95,939-byte file.'}
    $archiveHashBefore=Get-FxSha256 -Path $archiveFull
    if($archiveHashBefore -cne '0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164'){throw 'Original archive digest mismatch.'}

    $outputFull=[IO.Path]::GetFullPath($OutputDirectory)
    if(Test-Path -LiteralPath $outputFull){throw 'Evidence output directory already exists.'}
    New-Item -ItemType Directory -Path $outputFull -Force|Out-Null;$outputCreated=$true
    $workRoot=Join-Path $env:RUNNER_TEMP ('H4-E3-1-'+[guid]::NewGuid().ToString('N'))
    $originalRoot=Join-Path $workRoot 'Original';$diagnosticRoot=Join-Path $workRoot 'Diagnostic'
    New-Item -ItemType Directory -Path $originalRoot -Force|Out-Null
    New-Item -ItemType Directory -Path $diagnosticRoot -Force|Out-Null

    $stage='PINNED_ARCHIVE_MEMBER_EXTRACTION'
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $wanted=[ordered]@{'Sharnou-Compiler-Milestone6/Stage0/SharnouCompiler.ps1'='Stage0\SharnouCompiler.ps1';'Sharnou-Compiler-Milestone6/Tools/SharnouPEVerify.ps1'='Tools\SharnouPEVerify.ps1';'Sharnou-Compiler-Milestone6/Examples/Hello.sharnou'='Examples\Hello.sharnou'}
    $zip=[IO.Compression.ZipFile]::OpenRead($archiveFull);$members=New-Object 'System.Collections.Generic.List[object]'
    try{
        foreach($entryName in $wanted.Keys){
            $hits=@($zip.Entries|Where-Object{$_.FullName -ceq $entryName})
            if($hits.Count -ne 1){throw ('Expected one exact original member: '+$entryName)}
            $entry=$hits[0];$target=Join-Path $originalRoot $wanted[$entryName]
            $parent=Split-Path -Parent $target;if(-not(Test-Path -LiteralPath $parent -PathType Container)){New-Item -ItemType Directory -Path $parent -Force|Out-Null}
            $src=$entry.Open();$dst=[IO.File]::Open($target,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
            try{$buf=New-Object byte[] 32768;[long]$written=0;while(($read=$src.Read($buf,0,$buf.Length)) -gt 0){$written+=$read;if($written -gt [long]$entry.Length){throw ('Expanded member exceeded declared size: '+$entryName)};$dst.Write($buf,0,$read)};if($written -ne [long]$entry.Length){throw ('Member length mismatch: '+$entryName)}}finally{$dst.Dispose();$src.Dispose()}
            $members.Add([pscustomobject]@{archive_path=$entryName;relative_path=$wanted[$entryName];bytes=$written;sha256=(Get-FxSha256 -Path $target)})
        }
    }finally{$zip.Dispose()}
    $compiler=Join-Path $originalRoot 'Stage0\SharnouCompiler.ps1'
    $verifier=Join-Path $originalRoot 'Tools\SharnouPEVerify.ps1'
    $hello=Join-Path $originalRoot 'Examples\Hello.sharnou'
    $compilerHash=Get-FxSha256 -Path $compiler;$verifierHash=Get-FxSha256 -Path $verifier;$helloHash=Get-FxSha256 -Path $hello
    if($compilerHash -cne 'ddd8ba8a0d791c0562c0f0425342451457bbb2fe9cb2cc097436065becd258e9'){throw 'Archived compiler source hash mismatch.'}
    if($verifierHash -cne '613593ce105c3cb7ab892d6d9182f83e7070e85cdcd04478a10b525a7680eb80'){throw 'Archived verifier source hash mismatch.'}
    if($helloHash -cne '17c18d666842a2650cee78305d106bdcc8c37b736ccf0d2589b7a44f6c6220e7'){throw 'Archived Hello source hash mismatch.'}

    $stage='DIAGNOSTIC_COPY_PATCH'
    $sourceText=[IO.File]::ReadAllText($compiler)
    $pattern='(?s)\} catch \{\r?\n[ \t]+if \(Test-Path -LiteralPath \$outputFullPath\) \{ Remove-Item -LiteralPath \$outputFullPath -Force -ErrorAction SilentlyContinue \}\r?\n[ \t]+throw \("Linked image failed post-write validation: \{0\}" -f \$_.Exception.Message\)\r?\n\}'
    $patchCount=[regex]::Matches($sourceText,$pattern).Count
    if($patchCount -ne 1){throw ('Expected exactly one verifier-failure cleanup block; found '+$patchCount)}
    $replacement=@'
} catch {
    Write-Warning ("E.3.1 diagnostic-only capture: preserving rejected PE at {0}" -f $outputFullPath)
    throw ("Linked image failed post-write validation: {0}" -f $_.Exception.Message)
}
'@
    $patched=[regex]::Replace($sourceText,$pattern,[System.Text.RegularExpressions.MatchEvaluator]{param($m)$replacement})
    $dCompiler=Join-Path $diagnosticRoot 'Stage0\SharnouCompiler.ps1';$dVerifier=Join-Path $diagnosticRoot 'Tools\SharnouPEVerify.ps1';$dHello=Join-Path $diagnosticRoot 'Examples\Hello.sharnou'
    foreach($p in @($dCompiler,$dVerifier,$dHello)){$parent=Split-Path -Parent $p;if(-not(Test-Path -LiteralPath $parent -PathType Container)){New-Item -ItemType Directory -Path $parent -Force|Out-Null}}
    [IO.File]::WriteAllText($dCompiler,$patched,([Text.UTF8Encoding]::new($false)))
    [IO.File]::Copy($verifier,$dVerifier,$false);[IO.File]::Copy($hello,$dHello,$false)
    $diagnosticHash=Get-FxSha256 -Path $dCompiler
    if($diagnosticHash -ceq $compilerHash){throw 'Diagnostic source copy was not changed.'}
    if((Get-FxSha256 -Path $dVerifier) -cne $verifierHash -or (Get-FxSha256 -Path $dHello) -cne $helloHash){throw 'Diagnostic verifier or source copy differs from original.'}

    $stage='RETAIN_REJECTED_PE'
    $build=Join-Path $diagnosticRoot 'Build';New-Item -ItemType Directory -Path $build -Force|Out-Null
    $rejected=Join-Path $build 'Hello.exe'
    $process=Invoke-FxPowerShell -ScriptPath $dCompiler -WorkingDirectory $diagnosticRoot -Arguments @('-Source',$dHello,'-Output',$rejected) -TimeoutSeconds 600
    [IO.File]::WriteAllText((Join-Path $outputFull 'diagnostic-compiler.stdout.txt'),$process.stdout,([Text.UTF8Encoding]::new($false)))
    [IO.File]::WriteAllText((Join-Path $outputFull 'diagnostic-compiler.stderr.txt'),$process.stderr,([Text.UTF8Encoding]::new($false)))
    if($process.timed_out){throw 'Diagnostic compiler timed out.'}
    if(-not(Test-Path -LiteralPath $rejected -PathType Leaf)){throw 'Diagnostic compiler did not retain the rejected PE; no descriptor conclusion is permitted.'}
    $rejectedHash=Get-FxSha256 -Path $rejected;$rejectedBytes=(Get-Item -LiteralPath $rejected).Length
    $retained=Join-Path $outputFull 'Rejected-Hello.exe';[IO.File]::Copy($rejected,$retained,$false)
    if((Get-FxSha256 -Path $retained) -cne $rejectedHash){throw 'Retained PE copy hash does not match compiler output.'}

    $stage='INDEPENDENT_BYTE_LEVEL_PE_PARSER'
    $pe=Get-FxPeForensics -Path $retained
    Write-FxJson -Path (Join-Path $outputFull 'pe-import-forensics.v1.json') -Value $pe
    $archiveHashAfter=Get-FxSha256 -Path $archiveFull
    $compilerAfter=Get-FxSha256 -Path $compiler;$verifierAfter=Get-FxSha256 -Path $verifier
    if($archiveHashAfter -cne $archiveHashBefore -or $compilerAfter -cne $compilerHash -or $verifierAfter -cne $verifierHash){throw 'Pristine archive/compiler/verifier immutability check failed.'}
    $failureText='Import descriptor has a missing name or IAT.'
    $logText=[string]$process.stdout+[Environment]::NewLine+[string]$process.stderr
    $failureObserved=($logText.IndexOf($failureText,[StringComparison]::OrdinalIgnoreCase) -ge 0)
    $manifest=[ordered]@{
        schema_version=1;milestone='H.4.0-E.3.1'
        disposition=if($failureObserved){'REJECTED_PE_RETAINED_AND_PARSED_ROOT_CAUSE_UNIDENTIFIED'}else{'REJECTED_PE_RETAINED_FAILURE_SIGNATURE_NOT_CONFIRMED'}
        repository='Sharnou/Sharnou-Compiler';branch=$branch;commit=$commit;workflow_run_id=$env:GITHUB_RUN_ID;workflow_attempt=$env:GITHUB_RUN_ATTEMPT
        e2_dependency=[ordered]@{manifest_sha256=Get-FxSha256 -Path $e2Path;manifest_commit=$e2.commit;manifest_branch=$e2.branch;workflow_run_id=$e2.workflow_run_id;disposition=$e2.disposition}
        inputs=[ordered]@{archive_bytes=$ai.Length;archive_sha256_before=$archiveHashBefore;compiler_sha256=$compilerHash;verifier_sha256=$verifierHash;hello_source_sha256=$helloHash;selected_members=@($members.ToArray())}
        diagnostic_copy=[ordered]@{compiler_sha256=$diagnosticHash;exact_cleanup_catch_match_count=$patchCount;original_compiler_modified=$false;original_verifier_modified=$false;original_archive_modified=$false;archived_verifier_used=$true}
        compiler_process=[ordered]@{exit_code=$process.exit_code;timed_out=$process.timed_out;original_failure_signature=$failureText;original_failure_signature_observed=$failureObserved;stdout='diagnostic-compiler.stdout.txt';stderr='diagnostic-compiler.stderr.txt'}
        rejected_pe=[ordered]@{file='Rejected-Hello.exe';bytes=$rejectedBytes;sha256=$rejectedHash;parser_report='pe-import-forensics.v1.json'}
        parser=[ordered]@{machine=$pe.pe_header.machine;sections=$pe.pe_header.section_count;descriptor_slots_scanned=$pe.import_descriptors.scanned_slots;all_zero_terminator_found=$pe.import_descriptors.all_zero_terminator_found;import_iat_overlap=$pe.import_iat_intersection.overlaps;observed_overlap_bytes=$pe.import_iat_intersection.byte_count;root_cause_status='UNIDENTIFIED_PENDING_INDEPENDENT_REVIEW'}
        immutability=[ordered]@{archive_sha256_after=$archiveHashAfter;archive_unchanged=$true;compiler_unchanged=$true;verifier_unchanged=$true}
    }
    Write-FxJson -Path (Join-Path $outputFull 'e3-1-forensic-manifest.v1.json') -Value $manifest
    if(-not $failureObserved){throw 'PE was retained, but the exact historical verifier error was not reproduced.'}
    Write-Host ('E.3.1 retained and parsed rejected PE. SHA-256 '+$rejectedHash+'. Root cause remains UNIDENTIFIED pending independent review.')
}
catch{
    $failure=[ordered]@{schema_version=1;milestone='H.4.0-E.3.1';disposition='FORENSIC_CAPTURE_FAILED_CLOSED';branch=$env:GITHUB_REF_NAME;commit=$env:GITHUB_SHA;workflow_run_id=$env:GITHUB_RUN_ID;failure_stage=$stage;error_message=$_.Exception.Message;archive_sha256_before=$archiveHashBefore;compiler_sha256=$compilerHash;verifier_sha256=$verifierHash;hello_source_sha256=$helloHash;diagnostic_compiler_sha256=$diagnosticHash;rejected_pe_sha256=$rejectedHash;cleanup_catch_matches=$patchCount;original_archive_modified=$false;original_compiler_modified=$false;original_verifier_modified=$false;root_cause_claimed=$false}
    if($outputCreated -and (Test-Path -LiteralPath $outputFull -PathType Container)){try{Write-FxJson -Path (Join-Path $outputFull 'e3-1-failure-report.v1.json') -Value $failure}catch{Write-Warning ('Could not write E.3.1 failure report: '+$_.Exception.Message)}}
    Write-Error ('H.4.0-E.3.1 failed closed at '+$stage+': '+$_.Exception.Message)
    throw
}
finally{
    if($null -ne $archiveFull -and $null -ne $archiveHashBefore -and (Test-Path -LiteralPath $archiveFull -PathType Leaf)){
        if((Get-FxSha256 -Path $archiveFull) -cne $archiveHashBefore){Write-Error 'CRITICAL: original archive changed during E.3.1.'}
    }
    if($null -ne $workRoot -and (Test-Path -LiteralPath $workRoot -PathType Container)){
        try{Remove-Item -LiteralPath $workRoot -Recurse -Force -ErrorAction Stop}catch{Write-Warning ('Temporary forensic workspace cleanup failed: '+$_.Exception.Message)}
    }
}
