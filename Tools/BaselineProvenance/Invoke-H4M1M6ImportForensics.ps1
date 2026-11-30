[CmdletBinding()]
param([string]$ArchivePath,[string]$OutputDirectory,[switch]$ParserSelfTest)
Set-StrictMode -Version 2.0
$ErrorActionPreference='Stop'

function Get-FxSha256([string]$Path){
    $s=[IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read);$h=[Security.Cryptography.SHA256]::Create()
    try{return ([BitConverter]::ToString($h.ComputeHash($s))).Replace('-','').ToLowerInvariant()}finally{$h.Dispose();$s.Dispose()}
}
function Write-FxJson([string]$Path,[object]$Value){[IO.File]::WriteAllText($Path,(ConvertTo-Json -InputObject $Value -Depth 32),([Text.UTF8Encoding]::new($false)))}
function Read-FxU16([byte[]]$B,[long]$O){if($O -lt 0 -or $O -gt ($B.LongLength-2)){throw 'U16 out of bounds'};return [uint16]([uint32]$B[[int]$O] -bor (([uint32]$B[[int]($O+1)]) -shl 8))}
function Read-FxU32([byte[]]$B,[long]$O){if($O -lt 0 -or $O -gt ($B.LongLength-4)){throw 'U32 out of bounds'};return [uint32]([uint64]$B[[int]$O] -bor (([uint64]$B[[int]($O+1)]) -shl 8) -bor (([uint64]$B[[int]($O+2)]) -shl 16) -bor (([uint64]$B[[int]($O+3)]) -shl 24))}
function Get-FxHex([byte[]]$B,[long]$O,[int]$N){
    if($O -lt 0 -or $N -lt 0 -or $O -gt ($B.LongLength-$N)){throw 'Hex range out of bounds'}
    $a=New-Object 'System.Collections.Generic.List[string]';for($i=0;$i -lt $N;$i++){$a.Add(('{0:x2}' -f $B[[int]($O+$i)]))};return ($a -join '')
}
function Get-FxRvaMapping([long]$Rva,[long]$Length,[long]$Headers,[object[]]$Sections,[long]$FileLength){
    if($Rva -lt 0 -or $Length -lt 0 -or $Rva -gt 4294967295 -or ($Rva+$Length) -gt 4294967296){return [pscustomobject]@{valid=$false;file_offset=$null;section_index=$null;section=$null;error='RVA_RANGE_INVALID_OR_OVERFLOW'}}
    if($Rva -lt $Headers){
        if(($Rva+$Length) -le $Headers -and ($Rva+$Length) -le $FileLength){return [pscustomobject]@{valid=$true;file_offset=$Rva;section_index=$null;section='HEADERS';error=$null}}
        return [pscustomobject]@{valid=$false;file_offset=$null;section_index=$null;section='HEADERS';error='HEADER_RANGE_NOT_FILE_BACKED'}
    }
    $matches=New-Object 'System.Collections.Generic.List[object]'
    for($i=0;$i -lt $Sections.Count;$i++){
        $s=$Sections[$i];$start=[long]$s.virtual_address;$extent=[long][Math]::Max([long]$s.virtual_size,[long]$s.raw_size)
        if($Rva -ge $start -and $Rva -lt ($start+$extent)){$matches.Add([pscustomobject]@{section=$s;index=$i})}
    }
    if($matches.Count -gt 1){return [pscustomobject]@{valid=$false;file_offset=$null;section_index=$null;section=$null;error='AMBIGUOUS_OVERLAPPING_SECTION_RVA'}}
    if($matches.Count -eq 0){return [pscustomobject]@{valid=$false;file_offset=$null;section_index=$null;section=$null;error='RVA_NOT_MAPPED'}}
    $s=$matches[0].section;$delta=$Rva-[long]$s.virtual_address
    if(($delta+$Length) -gt [long]$s.raw_size){return [pscustomobject]@{valid=$false;file_offset=$null;section_index=$matches[0].index;section=$s.name;error='RVA_RANGE_NOT_BACKED_BY_RAW_BYTES'}}
    $off=[long]$s.raw_pointer+$delta
    if($off -lt 0 -or ($off+$Length) -gt $FileLength){return [pscustomobject]@{valid=$false;file_offset=$null;section_index=$matches[0].index;section=$s.name;error='MAPPED_FILE_RANGE_OUT_OF_BOUNDS'}}
    return [pscustomobject]@{valid=$true;file_offset=$off;section_index=$matches[0].index;section=$s.name;error=$null}
}
function Read-FxAsciiZAtRva([byte[]]$B,[long]$Rva,[long]$Headers,[object[]]$Sections,[int]$Limit=260){
    $m=Get-FxRvaMapping $Rva 1 $Headers $Sections $B.LongLength;if(-not $m.valid){return [pscustomobject]@{value=$null;file_offset=$null;error=$m.error}}
    $available=$Limit
    if($m.section -eq 'HEADERS'){$available=[int][Math]::Min($available,$Headers-$Rva)}
    else{$s=$Sections[[int]$m.section_index];$available=[int][Math]::Min($available,[long]$s.raw_size-($Rva-[long]$s.virtual_address))}
    $available=[int][Math]::Min($available,$B.LongLength-[long]$m.file_offset)
    $chars=New-Object 'System.Collections.Generic.List[byte]'
    for($i=0;$i -lt $available;$i++){$v=$B[[int]($m.file_offset+$i)];if($v -eq 0){return [pscustomobject]@{value=[Text.Encoding]::ASCII.GetString($chars.ToArray());file_offset=$m.file_offset;error=$null}};if($v -lt 32 -or $v -gt 126){return [pscustomobject]@{value=$null;file_offset=$m.file_offset;error='NON_PRINTABLE_OR_NON_ASCII_BYTE'}};$chars.Add($v)}
    return [pscustomobject]@{value=$null;file_offset=$m.file_offset;error='NO_NUL_WITHIN_STRING_BOUND'}
}
function Read-FxThunkTable([byte[]]$B,[long]$Rva,[long]$Headers,[object[]]$Sections,[int]$Limit=256){
    $entries=New-Object 'System.Collections.Generic.List[object]';$term=$false;$err=$null;$ordinalFloor=[UInt64]::Parse('9223372036854775808')
    for($i=0;$i -lt $Limit;$i++){$r=$Rva+([long]$i*8);$m=Get-FxRvaMapping $r 8 $Headers $Sections $B.LongLength;if(-not $m.valid){$err=$m.error;break};$v=[BitConverter]::ToUInt64($B,[int]$m.file_offset);$entries.Add([pscustomobject]@{index=$i;rva=('0x{0:x8}' -f $r);file_offset=('0x{0:x}' -f $m.file_offset);value=('0x{0:x16}' -f $v);raw_hex=Get-FxHex $B $m.file_offset 8;ordinal=($v -ge $ordinalFloor)});if($v -eq 0){$term=$true;break}}
    if(-not $term -and $null -eq $err){$err='THUNK_SCAN_LIMIT_REACHED_WITHOUT_ZERO'}
    return [pscustomobject]@{table_rva=('0x{0:x8}' -f $Rva);entries=@($entries.ToArray());terminated=$term;error=$err;maximum_entries=$Limit}
}
function Get-FxPeForensics([string]$Path){
    $b=[IO.File]::ReadAllBytes($Path);if($b.LongLength -lt 256 -or $b.LongLength -gt 268435456){throw 'Image size outside parser bound'}
    if((Read-FxU16 $b 0) -ne 0x5a4d){throw 'DOS MZ signature absent'}
    $pe=[long](Read-FxU32 $b 0x3c);if($pe -lt 64 -or ($pe+24) -gt $b.LongLength){throw 'e_lfanew outside image bounds'}
    if((Read-FxU32 $b $pe) -ne 0x4550){throw 'PE signature absent'}
    $coff=$pe+4;$machine=Read-FxU16 $b $coff;$count=Read-FxU16 $b ($coff+2);$stamp=Read-FxU32 $b ($coff+4);$optSize=Read-FxU16 $b ($coff+16)
    if($count -lt 1 -or $count -gt 96){throw 'Section count outside parser bound'}
    $opt=$coff+20;if(($opt+$optSize) -gt $b.LongLength -or $optSize -lt 112){throw 'Optional header truncated'}
    $magic=Read-FxU16 $b $opt;if($magic -ne 0x20b -or $machine -ne 0x8664){throw ('Expected AMD64 PE32+; machine 0x{0:x4}, magic 0x{1:x4}' -f $machine,$magic)}
    $imageBase=[BitConverter]::ToUInt64($b,[int]($opt+24));$sizeImage=Read-FxU32 $b ($opt+56);$sizeHeaders=Read-FxU32 $b ($opt+60);$numDirs=Read-FxU32 $b ($opt+108)
    $dirOff=$opt+112;$slots=[int][Math]::Min(16,[Math]::Floor(($optSize-112)/8));$dirErr=$null;if($numDirs -gt $slots){$dirCount=$slots;$dirErr='NumberOfRvaAndSizes exceeds available optional-header slots'}else{$dirCount=[int]$numDirs}
    $secOff=$opt+$optSize;if(($secOff+([long]$count*40)) -gt $b.LongLength){throw 'Section table truncated'}
    $sections=New-Object 'System.Collections.Generic.List[object]'
    for($i=0;$i -lt $count;$i++){$o=$secOff+([long]$i*40);$nb=New-Object byte[] 8;[Array]::Copy($b,[int]$o,$nb,0,8);$sections.Add([pscustomobject]@{index=$i;name=[Text.Encoding]::ASCII.GetString($nb).Trim([char]0);virtual_size=[long](Read-FxU32 $b ($o+8));virtual_address=[long](Read-FxU32 $b ($o+12));raw_size=[long](Read-FxU32 $b ($o+16));raw_pointer=[long](Read-FxU32 $b ($o+20));characteristics=('0x{0:x8}' -f (Read-FxU32 $b ($o+36)))})}
    $sa=@($sections.ToArray());$names=@('EXPORT','IMPORT','RESOURCE','EXCEPTION','SECURITY','BASERELOC','DEBUG','ARCHITECTURE','GLOBALPTR','TLS','LOAD_CONFIG','BOUND_IMPORT','IAT','DELAY_IMPORT','COM_DESCRIPTOR','RESERVED');$dirs=New-Object 'System.Collections.Generic.List[object]'
    for($i=0;$i -lt $dirCount;$i++){
        $o=$dirOff+([long]$i*8);$r=[long](Read-FxU32 $b $o);$sz=[long](Read-FxU32 $b ($o+4))
        $addressKind=if($i -eq 4){'FILE_OFFSET'}else{'RVA'}
        $rvaValue=if($i -eq 4){$null}else{('0x{0:x8}' -f $r)}
        $map=$null
        if($r -ne 0 -and $sz -gt 0){
            if($i -eq 4){
                if($r -le $b.LongLength -and $sz -le ($b.LongLength-$r)){$map=[pscustomobject]@{valid=$true;file_offset=$r;size=$sz;section='FILE';error=$null}}
                else{$map=[pscustomobject]@{valid=$false;file_offset=$null;size=$sz;section='FILE';error='CERTIFICATE_TABLE_FILE_RANGE_OUT_OF_BOUNDS'}}
            }
            else{$map=Get-FxRvaMapping $r 1 $sizeHeaders $sa $b.LongLength}
        }
        $dirs.Add([pscustomobject]@{index=$i;name=$names[$i];address_kind=$addressKind;address_value=('0x{0:x8}' -f $r);rva=$rvaValue;size=$sz;file_mapping=$map})
    }
    $imp=$null;$iat=$null;if($dirCount -gt 1){$imp=$dirs[1]};if($dirCount -gt 12){$iat=$dirs[12]}
    $overlap=[ordered]@{overlaps=$false;rva_start=$null;rva_end_exclusive=$null;byte_count=0;file_overlap_start=$null;file_overlap_end_exclusive=$null;file_overlap_bytes=0;import_rva=$null;import_size=0;iat_rva=$null;iat_size=0;mapping_error=$null}
    if($null -ne $imp -and $null -ne $iat){
        $ir=[long]([Convert]::ToUInt64($imp.rva.Substring(2),16));$is=[long]$imp.size;$tr=[long]([Convert]::ToUInt64($iat.rva.Substring(2),16));$ts=[long]$iat.size;$st=[Math]::Max($ir,$tr);$en=[Math]::Min(($ir+$is),($tr+$ts))
        $overlap.import_rva=$imp.rva;$overlap.import_size=$is;$overlap.iat_rva=$iat.rva;$overlap.iat_size=$ts
        if($en -gt $st){$overlap.overlaps=$true;$overlap.rva_start=('0x{0:x8}' -f $st);$overlap.rva_end_exclusive=('0x{0:x8}' -f $en);$overlap.byte_count=[long]($en-$st);$rm=Get-FxRvaMapping $st ($en-$st) $sizeHeaders $sa $b.LongLength;if($rm.valid){$overlap.file_overlap_start=('0x{0:x}' -f $rm.file_offset);$overlap.file_overlap_end_exclusive=('0x{0:x}' -f ($rm.file_offset+$en-$st));$overlap.file_overlap_bytes=[long]($en-$st)}else{$overlap.mapping_error=$rm.error}}
    }
    $descs=New-Object 'System.Collections.Generic.List[object]';$term=$false;$scanError=$null;$scanLimit=0
    if($null -ne $imp -and $imp.size -gt 0){
        if(($imp.size%20) -ne 0){$scanError='IMPORT_DIRECTORY_SIZE_NOT_MULTIPLE_OF_20'}
        $scanLimit=[int][Math]::Min(4096,[Math]::Floor([double]$imp.size/20));$ir=[long]([Convert]::ToUInt64($imp.rva.Substring(2),16))
        for($i=0;$i -lt $scanLimit;$i++){
            $dr=$ir+([long]$i*20);$m=Get-FxRvaMapping $dr 20 $sizeHeaders $sa $b.LongLength
            if(-not $m.valid){$scanError=$m.error;$descs.Add([pscustomobject]@{index=$i;rva=('0x{0:x8}' -f $dr);file_offset=$null;mapping_error=$m.error});break}
            $f=@();for($j=0;$j -lt 5;$j++){$f += [long](Read-FxU32 $b ($m.file_offset+([long]$j*4)))}
            $zero=$true;foreach($v in $f){if($v -ne 0){$zero=$false;break}}
            $dll=$null;$dllErr=$null;if($f[3] -ne 0){$d=Read-FxAsciiZAtRva $b $f[3] $sizeHeaders $sa;$dll=$d.value;$dllErr=$d.error}
            $descs.Add([pscustomobject]@{index=$i;rva=('0x{0:x8}' -f $dr);file_offset=('0x{0:x}' -f $m.file_offset);raw_hex=Get-FxHex $b $m.file_offset 20
                OriginalFirstThunk=$f[0];TimeDateStamp=$f[1];ForwarderChain=$f[2];Name=$f[3];FirstThunk=$f[4]
                field_hex=[ordered]@{OriginalFirstThunk=Get-FxHex $b $m.file_offset 4;TimeDateStamp=Get-FxHex $b ($m.file_offset+4) 4;ForwarderChain=Get-FxHex $b ($m.file_offset+8) 4;Name=Get-FxHex $b ($m.file_offset+12) 4;FirstThunk=Get-FxHex $b ($m.file_offset+16) 4}
                all_zero=[bool]$zero;name_rva_zero=([bool]($f[3] -eq 0));first_thunk_zero=([bool]($f[4] -eq 0));dll_name=$dll;dll_name_error=$dllErr})
            if($zero){$term=$true;break}
        }
    }else{$scanError='IMPORT_DIRECTORY_ABSENT_OR_EMPTY'}
    $thunks=New-Object 'System.Collections.Generic.List[object]'
    foreach($d in $descs){if($d.PSObject.Properties.Name -contains 'OriginalFirstThunk' -and $d.OriginalFirstThunk -ne 0){$thunks.Add([pscustomobject]@{descriptor_index=$d.index;role='ORIGINAL_FIRST_THUNK_LOOKUP';table=(Read-FxThunkTable $b $d.OriginalFirstThunk $sizeHeaders $sa)})};if($d.PSObject.Properties.Name -contains 'FirstThunk' -and $d.FirstThunk -ne 0){$thunks.Add([pscustomobject]@{descriptor_index=$d.index;role='FIRST_THUNK_IAT';table=(Read-FxThunkTable $b $d.FirstThunk $sizeHeaders $sa)})}}
    return [pscustomobject]@{
        schema_version=1;parser='H4-E3.1 bounded independent byte-level PE32+ parser';image_bytes=$b.LongLength;image_sha256=Get-FxSha256 $Path
        dos_header=[ordered]@{signature='MZ';e_lfanew=('0x{0:x}' -f $pe)}
        pe_header=[ordered]@{machine=('0x{0:x4}' -f $machine);section_count=$count;timestamp=('0x{0:x8}' -f $stamp);optional_magic=('0x{0:x4}' -f $magic);image_base=('0x{0:x16}' -f $imageBase);size_of_image=$sizeImage;size_of_headers=$sizeHeaders;NumberOfRvaAndSizes=$numDirs;available_directory_slots=$slots;directory_count_error=$dirErr}
        sections=$sa;data_directories=@($dirs.ToArray());import_iat_intersection=$overlap
        import_descriptors=[ordered]@{structure='IMAGE_IMPORT_DESCRIPTOR: five observed DWORD fields in declared table order';declared_size=if($null -ne $imp){[long]$imp.size}else{0};scanned_slots=$scanLimit;records=@($descs.ToArray());all_zero_terminator_found=$term;scan_error=$scanError;nonzero_fields_in_incomplete_descriptors=@($descs|Where-Object{($_.PSObject.Properties.Name -contains 'Name') -and ($_.Name -eq 0 -or $_.FirstThunk -eq 0)}|ForEach-Object{[pscustomobject]@{index=$_.index;name_rva_zero=($_.Name -eq 0);first_thunk_zero=($_.FirstThunk -eq 0)}})}
        thunk_tables=@($thunks.ToArray());root_cause_status='UNIDENTIFIED_PENDING_INDEPENDENT_REVIEW'
    }
}
function Set-FxU16([byte[]]$B,[int]$O,[uint16]$V){[Array]::Copy([BitConverter]::GetBytes($V),0,$B,$O,2)}
function Set-FxU32([byte[]]$B,[int]$O,[uint32]$V){[Array]::Copy([BitConverter]::GetBytes($V),0,$B,$O,4)}
function Set-FxU64([byte[]]$B,[int]$O,[UInt64]$V){[Array]::Copy([BitConverter]::GetBytes($V),0,$B,$O,8)}
function New-FxSyntheticPe([string]$Path,[string]$Mode){
    $b=New-Object byte[] 2048
    $b[0]=0x4d;$b[1]=0x5a;Set-FxU32 $b 0x3c 0x80;Set-FxU32 $b 0x80 0x4550
    Set-FxU16 $b 0x84 0x8664;Set-FxU16 $b 0x86 1;Set-FxU16 $b 0x94 0xf0
    $o=0x98;Set-FxU16 $b $o 0x20b
    [Array]::Copy([BitConverter]::GetBytes([UInt64]::Parse('5368709120')),0,$b,$o+24,8)
    Set-FxU32 $b ($o+56) 0x2000;Set-FxU32 $b ($o+60) 0x200;Set-FxU32 $b ($o+108) 16
    Set-FxU32 $b ($o+112+8) 0x1000;Set-FxU32 $b ($o+112+12) 40
    Set-FxU32 $b ($o+112+32) 0x700;Set-FxU32 $b ($o+112+36) 0x20
    Set-FxU32 $b ($o+112+96) 0x1040;Set-FxU32 $b ($o+112+100) 16
    $s=0x188;$name=[Text.Encoding]::ASCII.GetBytes('.idata');[Array]::Copy($name,0,$b,$s,$name.Length)
    Set-FxU32 $b ($s+8) 0x600;Set-FxU32 $b ($s+12) 0x1000;Set-FxU32 $b ($s+16) 0x600;Set-FxU32 $b ($s+20) 0x200;Set-FxU32 $b ($s+36) ([uint32]::Parse('3221225536'))
    $base=0x200;Set-FxU32 $b $base 0x1080;Set-FxU32 $b ($base+12) 0x10a0;Set-FxU32 $b ($base+16) 0x10c0
    Set-FxU64 $b 0x280 ([UInt64]0x10b0);Set-FxU64 $b 0x288 ([UInt64]0)
    Set-FxU64 $b 0x2c0 ([UInt64]0x10b0);Set-FxU64 $b 0x2c8 ([UInt64]0)
    $dll=[Text.Encoding]::ASCII.GetBytes('KERNEL32.dll');[Array]::Copy($dll,0,$b,0x2a0,$dll.Length);$b[0x2ac]=0
    switch($Mode){
        'MissingName' {Set-FxU32 $b ($base+12) 0}
        'MissingFirstThunk' {Set-FxU32 $b ($base+16) 0}
        'Overlap' {Set-FxU32 $b ($o+112+12) 0x80}
        'TruncatedTable' {Set-FxU32 $b ($o+112+8) 0x15f8;Set-FxU32 $b ($o+112+12) 20}
        'MissingTerminator' {Set-FxU32 $b ($base+20) 0x1080;Set-FxU32 $b ($base+32) 0x10a0;Set-FxU32 $b ($base+36) 0x10c0}
        'InvalidNameRva' {Set-FxU32 $b ($base+12) ([uint32]::Parse('3735928559'))}
    }
    [IO.File]::WriteAllBytes($Path,$b)
}
if($ParserSelfTest){
    $temp=Join-Path ([IO.Path]::GetTempPath()) ('H4-E3-1-parser-selftest-'+[guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $temp -Force|Out-Null
    $passed=0
    try{
        $valid=Join-Path $temp 'valid.exe';New-FxSyntheticPe $valid 'Valid';$p=Get-FxPeForensics $valid
        if(-not $p.import_descriptors.all_zero_terminator_found -or $p.import_descriptors.records.Count -ne 2){throw 'Valid descriptor/terminator test failed'};$passed++
        $security=@($p.data_directories|Where-Object{$_.index -eq 4})[0]
        if($security.address_kind -cne 'FILE_OFFSET' -or $null -ne $security.rva -or -not $security.file_mapping.valid -or $security.file_mapping.file_offset -ne 0x700){throw 'Security directory file-offset semantics test failed'};$passed++
        $missingName=Join-Path $temp 'missing-name.exe';New-FxSyntheticPe $missingName 'MissingName';$p=Get-FxPeForensics $missingName
        if($p.import_descriptors.records[0].Name -ne 0 -or $p.import_descriptors.records[0].FirstThunk -eq 0){throw 'Missing Name observation test failed'};$passed++
        $missingThunk=Join-Path $temp 'missing-first-thunk.exe';New-FxSyntheticPe $missingThunk 'MissingFirstThunk';$p=Get-FxPeForensics $missingThunk
        if($p.import_descriptors.records[0].FirstThunk -ne 0 -or $p.import_descriptors.records[0].Name -eq 0){throw 'Missing FirstThunk observation test failed'};$passed++
        $overlap=Join-Path $temp 'overlap.exe';New-FxSyntheticPe $overlap 'Overlap';$p=Get-FxPeForensics $overlap
        if(-not $p.import_iat_intersection.overlaps -or $p.import_iat_intersection.byte_count -ne 16){throw 'Observed directory overlap calculation test failed'};$passed++
        $truncated=Join-Path $temp 'truncated.exe';New-FxSyntheticPe $truncated 'TruncatedTable';$p=Get-FxPeForensics $truncated
        if($p.import_descriptors.scan_error -cne 'RVA_RANGE_NOT_BACKED_BY_RAW_BYTES'){throw 'Truncated descriptor mapping report test failed'};$passed++
        $noTerm=Join-Path $temp 'missing-terminator.exe';New-FxSyntheticPe $noTerm 'MissingTerminator';$p=Get-FxPeForensics $noTerm
        if($p.import_descriptors.all_zero_terminator_found){throw 'Missing terminator report test failed'};$passed++
        $badName=Join-Path $temp 'invalid-name.exe';New-FxSyntheticPe $badName 'InvalidNameRva';$p=Get-FxPeForensics $badName
        if($null -eq $p.import_descriptors.records[0].dll_name_error){throw 'Unmapped Name RVA observation test failed'};$passed++
        Write-Host ('E.3.1 synthetic PE parser tests: '+$passed+'/8 PASS.')
    }finally{Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue}
    if($passed -ne 8){throw 'Synthetic PE parser tests did not reach 8/8.'}
    exit 0
}

function Invoke-FxPowerShell([string]$ScriptPath,[string]$WorkingDirectory,[string[]]$Arguments,[int]$TimeoutSeconds){
    $exe=Join-Path $PSHOME 'powershell.exe';$args=@('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File','"'+$ScriptPath+'"');foreach($a in $Arguments){$args+=('"'+([string]$a).Replace('"','\"')+'"')}
    $p=New-Object System.Diagnostics.Process;$p.StartInfo=New-Object System.Diagnostics.ProcessStartInfo;$p.StartInfo.FileName=$exe;$p.StartInfo.Arguments=$args -join ' ';$p.StartInfo.WorkingDirectory=$WorkingDirectory;$p.StartInfo.UseShellExecute=$false;$p.StartInfo.CreateNoWindow=$true;$p.StartInfo.RedirectStandardOutput=$true;$p.StartInfo.RedirectStandardError=$true
    if(-not $p.Start()){throw 'Could not start isolated diagnostic compiler process'};$ot=$p.StandardOutput.ReadToEndAsync();$et=$p.StandardError.ReadToEndAsync();$done=$p.WaitForExit($TimeoutSeconds*1000)
    if(-not $done){$tk=Join-Path $env:SystemRoot 'System32\taskkill.exe';if(Test-Path -LiteralPath $tk){try{& $tk /PID $p.Id /T /F 2>&1|Out-Null}catch{}};try{if(-not $p.HasExited){$p.Kill()}}catch{};$p.WaitForExit()}
    $out=$ot.Result;$err=$et.Result;$code=if($done){[int]$p.ExitCode}else{-1};$p.Dispose();return [pscustomobject]@{timed_out=(-not $done);exit_code=$code;stdout=$out;stderr=$err}
}

$repoRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'));$archiveFull=$null;$outputFull=$null;$workRoot=$null;$outputCreated=$false
$stage='PREFLIGHT';$archiveHashBefore=$null;$compilerHash=$null;$verifierHash=$null;$helloHash=$null;$diagnosticHash=$null;$rejectedHash=$null;$patchCount=0;$process=$null
try{
    if($PSVersionTable.PSVersion.Major -ne 5 -or $PSVersionTable.PSVersion.Minor -ne 1){throw 'Requires Windows PowerShell 5.1'}
    if(-not [Environment]::Is64BitProcess -or -not [Environment]::Is64BitOperatingSystem){throw 'Requires 64-bit Windows PowerShell'}
    if([string]::IsNullOrWhiteSpace($env:RUNNER_TEMP) -or -not(Test-Path -LiteralPath $env:RUNNER_TEMP -PathType Container)){throw 'RUNNER_TEMP is invalid'}
    $branch=[string]$env:GITHUB_REF_NAME;$commit=[string]$env:GITHUB_SHA;if($commit -notmatch '^[0-9a-f]{40}$'){throw 'GITHUB_SHA malformed'}
    $head=(& git -C $repoRoot rev-parse HEAD 2>&1|Out-String).Trim();if($LASTEXITCODE -ne 0 -or $head -cne $commit){throw 'Checkout HEAD does not match workflow commit'}
    $e2Root=Join-Path $repoRoot 'Build\H4.0-E2-Evidence';$e2Path=Join-Path $e2Root 'windows-real-archive-run-manifest.v1.json'
    if(-not(Test-Path -LiteralPath $e2Path -PathType Leaf)){throw 'Same-run E.2 manifest is missing'};$e2=Get-Content -LiteralPath $e2Path -Raw|ConvertFrom-Json
    if([string]$e2.milestone -cne 'H.4.0-E.2' -or [string]$e2.disposition -cne 'WINDOWS_REAL_ARCHIVE_AUDIT_PASS'){throw 'Same-run E.2 is not PASS'}
    if([string]$e2.branch -cne $branch -or [string]$e2.commit -cne $commit -or [string]$e2.workflow_run_id -cne [string]$env:GITHUB_RUN_ID){throw 'E.2 evidence is not bound to this run, branch and commit'}
    if([string]$e2.inputs.m1_m6_sha256 -cne '0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164'){throw 'E.2 M1-M6 source hash mismatch'}
    if([long]$e2.evidence_package.bytes -ne 1639853 -or [string]$e2.evidence_package.sha256 -cne '6e9e7e496e2ac718234c6688108a1534f8828098e6517d546817ad0d638f6be6'){throw 'E.2 evidence package identity mismatch'}
    foreach($name in @('archive_audit_module','real_archive_runner','evidence_intake_runner')){
        $p=switch($name){'archive_audit_module'{Join-Path $repoRoot 'Tools\BaselineProvenance\SharnouBaselineArchiveAudit.psm1'}'real_archive_runner'{Join-Path $repoRoot 'Tools\BaselineProvenance\Run-H4BaselineProvenance.ps1'}'evidence_intake_runner'{Join-Path $repoRoot 'Tools\BaselineProvenance\Invoke-H4EvidencePackage.ps1'}}
        if(-not(Test-Path -LiteralPath $p -PathType Leaf) -or (Get-FxSha256 $p) -cne [string]$e2.tool_sha256.$name){throw ('E.2 tool hash mismatch: '+$name)}
    }
    foreach($o in $e2.outputs_sha256.PSObject.Properties){$p=Join-Path (Join-Path $e2Root 'Windows-Archive-Audit') ([string]$o.Name);if(-not(Test-Path -LiteralPath $p -PathType Leaf)){$p=Join-Path $e2Root ([string]$o.Name)};if(-not(Test-Path -LiteralPath $p -PathType Leaf) -or (Get-FxSha256 $p) -cne ([string]$o.Value).ToLowerInvariant()){throw ('E.2 output hash mismatch: '+$o.Name)}}
    $archiveFull=[IO.Path]::GetFullPath($ArchivePath);$tempPrefix=[IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\')+'\'
    if(-not $archiveFull.StartsWith($tempPrefix,[StringComparison]::OrdinalIgnoreCase)){throw 'Archive path is outside RUNNER_TEMP'}
    $ai=Get-Item -LiteralPath $archiveFull -Force;if(($ai.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or $ai.Length -ne 95939){throw 'Original archive is not a regular 95,939-byte file'}
    $archiveHashBefore=Get-FxSha256 $archiveFull;if($archiveHashBefore -cne '0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164'){throw 'Original archive hash mismatch'}
    $outputFull=[IO.Path]::GetFullPath($OutputDirectory);if(Test-Path -LiteralPath $outputFull){throw 'Evidence output already exists'};New-Item -ItemType Directory -Path $outputFull -Force|Out-Null;$outputCreated=$true
    $workRoot=Join-Path $env:RUNNER_TEMP ('H4-E3-1-'+[guid]::NewGuid().ToString('N'));$originalRoot=Join-Path $workRoot 'Original';$diagnosticRoot=Join-Path $workRoot 'Diagnostic'
    New-Item -ItemType Directory -Path $originalRoot -Force|Out-Null;New-Item -ItemType Directory -Path $diagnosticRoot -Force|Out-Null
    $stage='EXTRACT_PINNED_ARCHIVE_MEMBERS';Add-Type -AssemblyName System.IO.Compression;Add-Type -AssemblyName System.IO.Compression.FileSystem
    $wanted=[ordered]@{'Sharnou-Compiler-Milestone6/Stage0/SharnouCompiler.ps1'='Stage0\SharnouCompiler.ps1';'Sharnou-Compiler-Milestone6/Tools/SharnouPEVerify.ps1'='Tools\SharnouPEVerify.ps1';'Sharnou-Compiler-Milestone6/Examples/Hello.sharnou'='Examples\Hello.sharnou'}
    $zip=[IO.Compression.ZipFile]::OpenRead($archiveFull);$members=New-Object 'System.Collections.Generic.List[object]'
    try{foreach($entryName in $wanted.Keys){$hits=@($zip.Entries|Where-Object{$_.FullName -ceq $entryName});if($hits.Count -ne 1){throw ('Expected one exact archive entry: '+$entryName)};$entry=$hits[0];$target=Join-Path $originalRoot $wanted[$entryName];$parent=Split-Path -Parent $target;if(-not(Test-Path -LiteralPath $parent -PathType Container)){New-Item -ItemType Directory -Path $parent -Force|Out-Null};$src=$entry.Open();$dst=[IO.File]::Open($target,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None);try{$buf=New-Object byte[] 32768;[long]$written=0;while(($read=$src.Read($buf,0,$buf.Length)) -gt 0){$written+=$read;if($written -gt [long]$entry.Length){throw 'Archive entry expanded beyond declared size'};$dst.Write($buf,0,$read)};if($written -ne [long]$entry.Length){throw 'Archive entry length mismatch'}}finally{$dst.Dispose();$src.Dispose()};$members.Add([pscustomobject]@{archive_path=$entryName;relative_path=$wanted[$entryName];bytes=$written;sha256=(Get-FxSha256 $target)})}}finally{$zip.Dispose()}
    $compiler=Join-Path $originalRoot 'Stage0\SharnouCompiler.ps1';$verifier=Join-Path $originalRoot 'Tools\SharnouPEVerify.ps1';$hello=Join-Path $originalRoot 'Examples\Hello.sharnou'
    $compilerHash=Get-FxSha256 $compiler;$verifierHash=Get-FxSha256 $verifier;$helloHash=Get-FxSha256 $hello
    if($compilerHash -cne 'ddd8ba8a0d791c0562c0f0425342451457bbb2fe9cb2cc097436065becd258e9'){throw 'Archived compiler hash mismatch'}
    if($verifierHash -cne '613593ce105c3cb7ab892d6d9182f83e7070e85cdcd04478a10b525a7680eb80'){throw 'Archived verifier hash mismatch'}
    if($helloHash -cne '17c18d666842a2650cee78305d106bdcc8c37b736ccf0d2589b7a44f6c6220e7'){throw 'Archived Hello source hash mismatch'}

    $stage='PATCH_DIAGNOSTIC_COMPILER_COPY_ONLY';$text=[IO.File]::ReadAllText($compiler)
    $pattern='(?s)\} catch \{\r?\n[ \t]+if \(Test-Path -LiteralPath \$outputFullPath\) \{ Remove-Item -LiteralPath \$outputFullPath -Force -ErrorAction SilentlyContinue \}\r?\n[ \t]+throw \("Linked image failed post-write validation: \{0\}" -f \$_.Exception.Message\)\r?\n\}'
    $patchCount=[regex]::Matches($text,$pattern).Count;if($patchCount -ne 1){throw ('Expected exactly one original cleanup catch; observed '+$patchCount)}
    $replacement=@'
} catch {
    Write-Warning ("E.3.1 diagnostic-only capture: retaining rejected PE at {0}" -f $outputFullPath)
    throw ("Linked image failed post-write validation: {0}" -f $_.Exception.Message)
}
'@
    $patched=[regex]::Replace($text,$pattern,[System.Text.RegularExpressions.MatchEvaluator]{param($m)$replacement})
    $dCompiler=Join-Path $diagnosticRoot 'Stage0\SharnouCompiler.ps1';$dVerifier=Join-Path $diagnosticRoot 'Tools\SharnouPEVerify.ps1';$dHello=Join-Path $diagnosticRoot 'Examples\Hello.sharnou'
    foreach($p in @($dCompiler,$dVerifier,$dHello)){$parent=Split-Path -Parent $p;if(-not(Test-Path -LiteralPath $parent -PathType Container)){New-Item -ItemType Directory -Path $parent -Force|Out-Null}}
    [IO.File]::WriteAllText($dCompiler,$patched,([Text.UTF8Encoding]::new($false)));[IO.File]::Copy($verifier,$dVerifier,$false);[IO.File]::Copy($hello,$dHello,$false)
    $diagnosticHash=Get-FxSha256 $dCompiler;if($diagnosticHash -ceq $compilerHash){throw 'Diagnostic compiler copy did not differ from archived source'}
    if((Get-FxSha256 $dVerifier) -cne $verifierHash -or (Get-FxSha256 $dHello) -cne $helloHash){throw 'Diagnostic workspace verifier or Hello file differs from original'}
    $diagnosticCompilerEvidence=Join-Path $outputFull 'diagnostic-only-SharnouCompiler.ps1'
    [IO.File]::Copy($dCompiler,$diagnosticCompilerEvidence,$false)
    if((Get-FxSha256 $diagnosticCompilerEvidence) -cne $diagnosticHash){throw 'Retained diagnostic compiler copy hash mismatch'}

    $stage='RETAIN_REJECTED_PE_BEFORE_ANALYSIS';$build=Join-Path $diagnosticRoot 'Build';New-Item -ItemType Directory -Path $build -Force|Out-Null;$rejected=Join-Path $build 'Hello.exe'
    $process=Invoke-FxPowerShell $dCompiler $diagnosticRoot @('-Source',$dHello,'-Output',$rejected) 600
    [IO.File]::WriteAllText((Join-Path $outputFull 'diagnostic-compiler.stdout.txt'),$process.stdout,([Text.UTF8Encoding]::new($false)))
    [IO.File]::WriteAllText((Join-Path $outputFull 'diagnostic-compiler.stderr.txt'),$process.stderr,([Text.UTF8Encoding]::new($false)))
    if($process.timed_out){throw 'Diagnostic compiler timed out'}
    if(-not(Test-Path -LiteralPath $rejected -PathType Leaf)){throw 'Diagnostic compiler did not retain the rejected PE; no descriptor conclusion is permitted'}
    $rejectedHash=Get-FxSha256 $rejected;$rejectedBytes=(Get-Item -LiteralPath $rejected).Length;$retained=Join-Path $outputFull 'Rejected-Hello.exe';[IO.File]::Copy($rejected,$retained,$false)
    if((Get-FxSha256 $retained) -cne $rejectedHash){throw 'Retained PE copy hash mismatch'}

    $stage='INDEPENDENT_PE_BYTE_PARSING';$pe=Get-FxPeForensics $retained;Write-FxJson (Join-Path $outputFull 'pe-import-forensics.v1.json') $pe
    $archiveHashAfter=Get-FxSha256 $archiveFull;$compilerAfter=Get-FxSha256 $compiler;$verifierAfter=Get-FxSha256 $verifier
    $diagnosticCompilerAfter=Get-FxSha256 $dCompiler;$diagnosticVerifierAfter=Get-FxSha256 $dVerifier;$diagnosticHelloAfter=Get-FxSha256 $dHello
    if($archiveHashAfter -cne $archiveHashBefore -or $compilerAfter -cne $compilerHash -or $verifierAfter -cne $verifierHash){throw 'Original archive/compiler/verifier immutability failed'}
    if($diagnosticCompilerAfter -cne $diagnosticHash -or $diagnosticVerifierAfter -cne $verifierHash -or $diagnosticHelloAfter -cne $helloHash){throw 'Diagnostic compiler/verifier/Hello workspace changed during execution'}
    $failureText='Import descriptor has a missing name or IAT.';$allLog=[string]$process.stdout+[Environment]::NewLine+[string]$process.stderr
    $failureObserved=($process.exit_code -ne 0 -and $allLog.IndexOf($failureText,[StringComparison]::OrdinalIgnoreCase) -ge 0)
    $manifest=[ordered]@{
        schema_version=1;milestone='H.4.0-E.3.1';disposition=if($failureObserved){'REJECTED_PE_RETAINED_AND_PARSED_ROOT_CAUSE_UNIDENTIFIED'}else{'REJECTED_PE_RETAINED_FAILURE_SIGNATURE_NOT_CONFIRMED'}
        repository='Sharnou/Sharnou-Compiler';branch=$branch;commit=$commit;workflow_run_id=$env:GITHUB_RUN_ID;workflow_attempt=$env:GITHUB_RUN_ATTEMPT
        e2_dependency=[ordered]@{manifest_sha256=Get-FxSha256 $e2Path;manifest_commit=$e2.commit;manifest_branch=$e2.branch;workflow_run_id=$e2.workflow_run_id;disposition=$e2.disposition}
        inputs=[ordered]@{archive_bytes=$ai.Length;archive_sha256_before=$archiveHashBefore;compiler_sha256=$compilerHash;verifier_sha256=$verifierHash;hello_source_sha256=$helloHash;selected_members=@($members.ToArray())}
        diagnostic_copy=[ordered]@{compiler_sha256=$diagnosticHash;retained_compiler_file='diagnostic-only-SharnouCompiler.ps1';compiler_sha256_after=$diagnosticCompilerAfter;verifier_sha256_after=$diagnosticVerifierAfter;hello_source_sha256_after=$diagnosticHelloAfter;exact_cleanup_catch_match_count=$patchCount;original_compiler_modified=$false;original_verifier_modified=$false;original_archive_modified=$false;archived_verifier_used=$true}
        compiler_process=[ordered]@{exit_code=$process.exit_code;timed_out=$process.timed_out;original_failure_signature=$failureText;original_failure_signature_observed=$failureObserved;stdout='diagnostic-compiler.stdout.txt';stderr='diagnostic-compiler.stderr.txt'}
        rejected_pe=[ordered]@{file='Rejected-Hello.exe';bytes=$rejectedBytes;sha256=$rejectedHash;parser_report='pe-import-forensics.v1.json'}
        parser=[ordered]@{machine=$pe.pe_header.machine;sections=$pe.pe_header.section_count;descriptor_slots_scanned=$pe.import_descriptors.scanned_slots;all_zero_terminator_found=$pe.import_descriptors.all_zero_terminator_found;import_iat_overlap=$pe.import_iat_intersection.overlaps;observed_overlap_bytes=$pe.import_iat_intersection.byte_count;root_cause_status='UNIDENTIFIED_PENDING_INDEPENDENT_REVIEW'}
        immutability=[ordered]@{archive_sha256_after=$archiveHashAfter;archive_unchanged=$true;compiler_unchanged=$true;verifier_unchanged=$true}
    }
    Write-FxJson (Join-Path $outputFull 'e3-1-forensic-manifest.v1.json') $manifest
    if(-not $failureObserved){throw 'PE retained but original verifier failure signature was not reproduced'}
    Write-Host ('E.3.1 rejected PE retained and parsed. SHA-256 '+$rejectedHash+'. Root cause remains UNIDENTIFIED pending independent review.')
}
catch{
    $failure=[ordered]@{schema_version=1;milestone='H.4.0-E.3.1';disposition='FORENSIC_CAPTURE_FAILED_CLOSED';branch=$env:GITHUB_REF_NAME;commit=$env:GITHUB_SHA;workflow_run_id=$env:GITHUB_RUN_ID;failure_stage=$stage;error_message=$_.Exception.Message;archive_sha256_before=$archiveHashBefore;compiler_sha256=$compilerHash;verifier_sha256=$verifierHash;hello_source_sha256=$helloHash;diagnostic_compiler_sha256=$diagnosticHash;rejected_pe_sha256=$rejectedHash;cleanup_catch_matches=$patchCount;original_archive_modified=$false;original_compiler_modified=$false;original_verifier_modified=$false;root_cause_claimed=$false}
    if($outputCreated -and (Test-Path -LiteralPath $outputFull -PathType Container)){try{Write-FxJson (Join-Path $outputFull 'e3-1-failure-report.v1.json') $failure}catch{Write-Warning ('Failure report write failed: '+$_.Exception.Message)}}
    Write-Error ('H.4.0-E.3.1 failed closed at '+$stage+': '+$_.Exception.Message);throw
}
finally{
    if($null -ne $archiveFull -and $null -ne $archiveHashBefore -and (Test-Path -LiteralPath $archiveFull -PathType Leaf)){if((Get-FxSha256 $archiveFull) -cne $archiveHashBefore){Write-Error 'CRITICAL: original archive changed during forensics'}}
    if($null -ne $workRoot -and (Test-Path -LiteralPath $workRoot -PathType Container)){try{Remove-Item -LiteralPath $workRoot -Recurse -Force -ErrorAction Stop}catch{Write-Warning ('Temporary workspace cleanup failed: '+$_.Exception.Message)}}
}
