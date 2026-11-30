[CmdletBinding()]
param()
Set-StrictMode -Version 2.0
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$compiler=Join-Path $root 'Stage0\SharnouCompiler.ps1'
$verifier=Join-Path $root 'Tools\SharnouPEVerify.ps1'
$fixture=Join-Path $root 'Examples\ControlFlow\ComparisonPrecedence.sharnou'
$out=Join-Path $root 'Build\CA491FullMutationMatrix'
if(Test-Path $out){Remove-Item $out -Recurse -Force}
New-Item -ItemType Directory -Path $out -Force|Out-Null
function U16([byte[]]$b,[int]$o){[BitConverter]::ToUInt16($b,$o)}
function U32([byte[]]$b,[int]$o){[BitConverter]::ToUInt32($b,$o)}
function W16([byte[]]$b,[int]$o,[UInt16]$v){[Buffer]::BlockCopy([BitConverter]::GetBytes($v),0,$b,$o,2)}
function W32([byte[]]$b,[int]$o,[UInt32]$v){[Buffer]::BlockCopy([BitConverter]::GetBytes($v),0,$b,$o,4)}
function Copy-Bytes([byte[]]$b){$c=[byte[]]::new($b.Length);[Buffer]::BlockCopy($b,0,$c,0,$b.Length);return ,$c}
function Check([string]$name,[byte[]]$bytes,[bool]$accept,[string]$diagnostic){
 $path=Join-Path $out ($name+'.exe');[IO.File]::WriteAllBytes($path,$bytes)
 $actual=$true;$message=''
 try{$null=@(& $verifier -Path $path 2>&1)}catch{$actual=$false;$message=[string]$_.Exception.Message}
 if($actual -ne $accept){throw "CA-4.9.1 $name acceptance mismatch; accepted=$actual; diagnostic=$message"}
 if(-not $accept -and -not $message.Contains($diagnostic)){throw "CA-4.9.1 $name diagnostic mismatch; expected='$diagnostic'; actual='$message'"}
 $script:results.Add([pscustomobject]@{name=$name;expected_accept=$accept;actual_accept=$actual;expected_diagnostic=$diagnostic;actual_diagnostic=$message;sha256=(Get-FileHash $path -Algorithm SHA256).Hash.ToLowerInvariant()})
 Write-Host "CA-4.9.1 PASS: $name"
}
$script:results=New-Object 'System.Collections.Generic.List[object]'
& $compiler -Source $fixture -Output (Join-Path $out 'baseline.exe')
$base=[IO.File]::ReadAllBytes((Join-Path $out 'baseline.exe'))
$pe=[int](U32 $base 0x3c);$opt=$pe+24;$optSize=[int](U16 $base ($pe+20));$dirs=$opt+112
if((U16 $base $opt)-ne 0x20b -or $optSize -lt 240){throw 'Fixture must be a complete PE32+ image.'}
$names=@('Export','Import','Resource','Exception','Security','BaseRelocation','Debug','Architecture','GlobalPointer','TLS','LoadConfiguration','BoundImport','IAT','DelayImport','CLR','Reserved')
$sectionTable=$opt+$optSize
$sectionCount=[int](U16 $base ($pe+6))
$globalPointerRva=[UInt32]0
for($sectionIndex=0;$sectionIndex -lt $sectionCount;$sectionIndex++){
 $sectionHeader=$sectionTable+($sectionIndex*40)
 $sectionName=[Text.Encoding]::ASCII.GetString($base,$sectionHeader,8).Trim([char[]]@(0))
 if($sectionName -eq '.rdata'){$globalPointerRva=[UInt32](U32 $base ($sectionHeader+12));break}
}
if($globalPointerRva -eq 0){throw 'Fixture has no raw-backed .rdata section for the GlobalPointer positive control.'}
$textRva=[UInt64]0;$textRawSize=[UInt64]0;$nextSectionRva=[UInt64]::MaxValue
for($sectionIndex=0;$sectionIndex -lt $sectionCount;$sectionIndex++){
 $sectionHeader=$sectionTable+($sectionIndex*40)
 $sectionName=[Text.Encoding]::ASCII.GetString($base,$sectionHeader,8).Trim([char[]]@(0))
 $sectionRva=[UInt64](U32 $base ($sectionHeader+12))
 if($sectionName -eq '.text'){$textRva=$sectionRva;$textRawSize=[UInt64](U32 $base ($sectionHeader+16))}
}
if($textRva -eq 0 -or $textRawSize -eq 0){throw 'Fixture has no non-empty .text section for RVA backing-boundary controls.'}
$unbackedRva=$textRva+$textRawSize
for($sectionIndex=0;$sectionIndex -lt $sectionCount;$sectionIndex++){
 $sectionHeader=$sectionTable+($sectionIndex*40)
 $sectionRva=[UInt64](U32 $base ($sectionHeader+12))
 if($sectionRva -gt $textRva -and $sectionRva -lt $nextSectionRva){$nextSectionRva=$sectionRva}
}
if($unbackedRva -ge $nextSectionRva -or $unbackedRva -ge [UInt64](U32 $base ($opt+56))){throw 'Fixture has no in-image unbacked RVA gap after .text.'}
$script:baselinePath=Join-Path $out 'baseline.exe'
Check 'Clean-Stage0-Baseline' (Copy-Bytes $base) $true ''
$b=Copy-Bytes $base;W32 $b ($opt+108) ([UInt32]17)
Check 'DirectoryCount-Exceeds-Physical-Slots' $b $false 'NumberOfRvaAndSizes exceeds complete data-directory slots'
$b=Copy-Bytes $base;W32 $b ($opt+108) ([UInt32]15)
Check 'DirectoryCount-Below-Stage0-Minimum' $b $false 'PE data-directory count is less than 16.'
$b=Copy-Bytes $base;W16 $b ($pe+20) ([UInt16]248);W32 $b ($opt+108) ([UInt32]17)
Check 'DirectoryCount-Within-Physical-Slots-But-Outside-Stage0-Profile' $b $false 'Stage0 PE profile supports exactly the standard 16 data-directory entries.'
$b=Copy-Bytes $base;W16 $b ($pe+20) ([UInt16]239)
Check 'OptionalHeader-Below-Complete-PE32Plus-Size' $b $false 'Expected six sections including x64 unwind tables and a complete PE32+ optional header.'
$b=Copy-Bytes $base;W16 $b ($pe+20) ([UInt16]65535)
Check 'OptionalHeader-Extends-Past-File' $b $false 'Optional header extends beyond end of file.'
for($i=0;$i -lt 16;$i++){
 $entry=$names[$i];$addr=$dirs+($i*8);$size=$addr+4
 if($i -eq 8){
  $b=Copy-Bytes $base;W32 $b $addr $globalPointerRva
  Check 'GlobalPointer-Valid-Nonzero-RVA-Zero-Size' $b $true ''
  $b=Copy-Bytes $base;W32 $b $size ([UInt32]1)
  Check 'GlobalPointer-Invalid-Nonzero-Size' $b $false 'GlobalPointer data-directory Size must be zero.'
  $b=Copy-Bytes $base;W32 $b $addr ([UInt32](U32 $base ($opt+56)))
  Check 'GlobalPointer-RVA-Outside-SizeOfImage' $b $false 'GlobalPointer RVA is outside SizeOfImage.'
  continue
 }
 foreach($shape in @('AddressNonzeroSizeZero','AddressZeroSizeNonzero')){
  $b=Copy-Bytes $base
  if($shape -eq 'AddressNonzeroSizeZero'){W32 $b $addr ([UInt32]0x2000);W32 $b $size ([UInt32]0)}
  else{W32 $b $addr ([UInt32]0);W32 $b $size ([UInt32]1)}
  if($i -eq 7){$diag="Reserved PE data-directory entry 'Architecture' must be zero."}
  elseif($i -eq 15){$diag="Reserved PE data-directory entry 'Reserved' must be zero."}
  else{$diag="PE data-directory entry '$entry' has a half-zero address/size pair."}
  Check ("Directory-{0:D2}-{1}-{2}" -f $i,$entry,$shape) $b $false $diag
 }
}
foreach($i in @(0,2,6,7,9,10,11,13,14,15)){
 $entry=$names[$i];$b=Copy-Bytes $base;W32 $b ($dirs+($i*8)) ([UInt32]0x2000);W32 $b ($dirs+($i*8)+4) ([UInt32]1)
 if($i -eq 7 -or $i -eq 15){$diag="Reserved PE data-directory entry '$entry' must be zero."}
 else{$diag="Stage0 PE profile does not support nonzero '$entry' data directory."}
 Check "UnsupportedDirectory-$entry-Nonzero" $b $false $diag
}
foreach($case in @(
 @{name='Export-Overlaps-Import';rva=[UInt32]0x3680;size=[UInt32]0xF0},
 @{name='Export-Crosses-SizeOfImage';rva=[UInt32]0x6ff8;size=[UInt32]0x40},
 @{name='Export-RVA-Size-Overflow';rva=[UInt32]4294967280;size=[UInt32]0x40},
 @{name='Export-Unbacked-RVA';rva=[UInt32]0x1fff;size=[UInt32]1}
)){
 $b=Copy-Bytes $base;W32 $b $dirs $case.rva;W32 $b ($dirs+4) $case.size
 Check $case.name $b $false "Stage0 PE profile does not support nonzero 'Export' data directory."
}

# Verify common RVA extent arithmetic and raw backing for every supported RVA directory,
# rather than relying only on type-specific Import/.pdata/.reloc/IAT section checks.
foreach($entryIndex in @(1,3,5,12)){
 $entryName=$names[$entryIndex];$entryOffset=$dirs+($entryIndex*8)
 $expectedRangeDiag="$entryName directory RVA range overflows or exceeds SizeOfImage."
 $b=Copy-Bytes $base;W32 $b $entryOffset ([UInt32]4294967280);W32 $b ($entryOffset+4) ([UInt32]0x40)
 Check "$entryName-RVA-32Bit-Overflow" $b $false $expectedRangeDiag
 $b=Copy-Bytes $base;W32 $b $entryOffset ([UInt32]([UInt64](U32 $base ($opt+56))-8));W32 $b ($entryOffset+4) ([UInt32]0x20)
 Check "$entryName-RVA-Crosses-SizeOfImage" $b $false $expectedRangeDiag
 $b=Copy-Bytes $base;W32 $b $entryOffset ([UInt32]$unbackedRva);W32 $b ($entryOffset+4) ([UInt32]1)
 Check "$entryName-RVA-Not-Raw-Backed" $b $false 'is not backed by section data.'
}
$sec=$dirs+4*8
$b=Copy-Bytes $base;W32 $b $sec ([UInt32]4294967280);W32 $b ($sec+4) ([UInt32]64)
Check 'Security-File-Offset-Out-Of-File' $b $false 'Security directory file-offset range exceeds file bounds.'
$b=Copy-Bytes $base;W32 $b $sec ([UInt32]4294967288);W32 $b ($sec+4) ([UInt32]32)
Check 'Security-File-Offset-Overflow' $b $false 'Security directory file-offset range exceeds file bounds.'
$b=Copy-Bytes $base;W32 $b $sec ([UInt32]0x1df1);W32 $b ($sec+4) ([UInt32]8)
Check 'Security-File-Offset-Misaligned' $b $false 'Security directory file offset is not 8-byte aligned.'
$b=Copy-Bytes $base;W32 $b $sec ([UInt32]0x1df8);W32 $b ($sec+4) ([UInt32]4)
Check 'Security-Certificate-Header-Truncated' $b $false 'WIN_CERTIFICATE header is truncated.'
foreach($cert in @(
 @{name='Length-Zero';length=[UInt32]0;revision=[UInt16]0x0200;type=[UInt16]2;size=[UInt32]8;diag='WIN_CERTIFICATE header fields or dwLength are invalid.'},
 @{name='Revision-Invalid';length=[UInt32]8;revision=[UInt16]0x0101;type=[UInt16]2;size=[UInt32]8;diag='WIN_CERTIFICATE header fields or dwLength are invalid.'},
 @{name='Type-Zero';length=[UInt32]8;revision=[UInt16]0x0200;type=[UInt16]0;size=[UInt32]8;diag='WIN_CERTIFICATE header fields or dwLength are invalid.'},
 @{name='Padded-Length-Overrun';length=[UInt32]9;revision=[UInt16]0x0200;type=[UInt16]2;size=[UInt32]9;diag='WIN_CERTIFICATE padded length exceeds Security directory size.'}
)){
 $b=Copy-Bytes $base;W32 $b $sec ([UInt32]0x1df0);W32 $b ($sec+4) $cert.size;W32 $b 0x1df0 $cert.length;W16 $b 0x1df4 $cert.revision;W16 $b 0x1df6 $cert.type
 Check ("Security-Certificate-"+$cert.name) $b $false $cert.diag
}
# Certificate-table file offsets must not alias bytes mapped as PE headers or section data.
$firstSectionRaw=[UInt64](U32 $base ($sectionTable+20))
$b=Copy-Bytes $base;W32 $b $sec ([UInt32]$firstSectionRaw);W32 $b ($sec+4) ([UInt32]16)
W32 $b ([int]$firstSectionRaw) ([UInt32]16);W16 $b ([int]$firstSectionRaw+4) ([UInt16]0x0200);W16 $b ([int]$firstSectionRaw+6) ([UInt16]2)
Check 'Security-Certificate-Overlaps-Section-Raw-Data' $b $false 'Security directory file range overlaps PE headers or section raw data.'
$headerOverlapOffset=[UInt32]([Math]::Floor(([double]((U32 $base ($opt+60))-16))/8.0)*8.0)
if($headerOverlapOffset -lt ($sectionTable+($sectionCount*40))){throw 'No aligned header slack is available for the Security overlap control.'}
$b=Copy-Bytes $base;W32 $b $sec $headerOverlapOffset;W32 $b ($sec+4) ([UInt32]16)
W32 $b ([int]$headerOverlapOffset) ([UInt32]16);W16 $b ([int]$headerOverlapOffset+4) ([UInt16]0x0200);W16 $b ([int]$headerOverlapOffset+6) ([UInt16]2)
Check 'Security-Certificate-Overlaps-PE-Headers' $b $false 'Security directory file range overlaps PE headers or section raw data.'
$offset=[UInt64]([Math]::Ceiling([double]$base.Length/8.0)*8.0)
$extended=Copy-Bytes $base;[Array]::Resize([ref]$extended,[int]($offset+16))
W32 $extended ([int]$offset) ([UInt32]16);W16 $extended ([int]($offset+4)) ([UInt16]0x0200);W16 $extended ([int]($offset+6)) ([UInt16]2)
W32 $extended $sec ([UInt32]$offset);W32 $extended ($sec+4) ([UInt32]16)
Check 'Security-Valid-Bounded-WIN-CERTIFICATE' $extended $true ''
$multi=[byte[]]::new([int]($offset+32));[Buffer]::BlockCopy($base,0,$multi,0,$base.Length)
W32 $multi ([int]$offset) ([UInt32]16);W16 $multi ([int]$offset+4) ([UInt16]0x0200);W16 $multi ([int]$offset+6) ([UInt16]2)
W32 $multi ([int]$offset+16) ([UInt32]16);W16 $multi ([int]$offset+20) ([UInt16]0x0100);W16 $multi ([int]$offset+22) ([UInt16]1)
W32 $multi $sec ([UInt32]$offset);W32 $multi ($sec+4) ([UInt32]32)
Check 'Security-Valid-Multiple-Unique-Certificates' $multi $true ''
$duplicateType=Copy-Bytes $multi;W16 $duplicateType ([int]$offset+22) ([UInt16]2)
Check 'Security-Duplicate-Certificate-Type' $duplicateType $false 'WIN_CERTIFICATE wCertificateType values are not unique.'
$duplicateRevision=Copy-Bytes $multi;W16 $duplicateRevision ([int]$offset+20) ([UInt16]0x0200)
Check 'Security-Duplicate-Certificate-Revision' $duplicateRevision $false 'WIN_CERTIFICATE wRevision values are not unique.'
# Existing supported-directory guard controls remain exact-diagnostic tests.
foreach($g in @(
 @{name='Import-Outside-Idata';index=1;rva=[UInt32]0x6000;size=[UInt32]0x20;diag='Import directory is outside .idata.'},
 @{name='Exception-Outside-Pdata';index=3;rva=[UInt32]0x4000;size=[UInt32]0x0c;diag='x64 exception directory must cover the complete .pdata runtime-function table.'},
 @{name='BaseRelocation-Outside-Reloc';index=5;rva=[UInt32]0x3000;size=[UInt32]0x0c;diag='Relocation directory is outside .reloc.'},
 @{name='IAT-Outside-Idata';index=12;rva=[UInt32]0x5000;size=[UInt32]0x20;diag='IAT directory is outside .idata.'}
)){
 $b=Copy-Bytes $base;$o=$dirs+($g.index*8);W32 $b $o $g.rva;W32 $b ($o+4) $g.size
 Check $g.name $b $false $g.diag
}
$report=[pscustomobject]@{
 schema='ca4-9-1-full-mutation-matrix.v1'
 repository='Sharnou/Sharnou-Compiler'
 tested_commit=[string]$env:GITHUB_SHA
 workflow_run_id=[string]$env:GITHUB_RUN_ID
 workflow_run_attempt=[string]$env:GITHUB_RUN_ATTEMPT
 runner_os=[string]$env:RUNNER_OS
 powershell_version=$PSVersionTable.PSVersion.ToString()
 verifier_sha256=(Get-FileHash -LiteralPath $verifier -Algorithm SHA256).Hash.ToLowerInvariant()
 test_driver_sha256=(Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash.ToLowerInvariant()
 baseline=[pscustomobject]@{byte_length=$base.Length;sha256=(Get-FileHash -LiteralPath (Join-Path $out 'baseline.exe') -Algorithm SHA256).Hash.ToLowerInvariant();pe_machine=('0x{0:X4}' -f (U16 $base ($pe+4)));optional_header_magic=('0x{0:X4}' -f (U16 $base $opt));size_of_optional_header=$optSize;number_of_rva_and_sizes=(U32 $base ($opt+108));size_of_image=(U32 $base ($opt+56))}
 case_count=$script:results.Count
 passed=$script:results.Count
 failed=0
 cases=$script:results.ToArray()
 frozen_e3_2_reference_modified=$false
 historical_m1_m6_reference_modified=$false
}
$reportPath=Join-Path $out 'ca4-9-1-full-mutation-matrix.v1.json'
$report|ConvertTo-Json -Depth 10|Set-Content -LiteralPath $reportPath -Encoding UTF8
Write-Host "CA-4.9.1 PASS: $($script:results.Count) complete matrix cases."
