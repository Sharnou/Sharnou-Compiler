[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compiler=Join-Path $root 'Stage0\SharnouCompiler.ps1'
$verifier=Join-Path $root 'Tools\SharnouPEVerify.ps1'
$manifestPath=Join-Path $root 'Manifests\Win64NativeImports.v1.json'
$fixture=Join-Path $PSScriptRoot 'A4\TypedNativeImports.sharnou'
$badType=Join-Path $PSScriptRoot 'A4\RejectPointerScalarMismatch.sharnou'
$badName=Join-Path $PSScriptRoot 'A4\RejectUnregisteredImport.sharnou'
$build=Join-Path $root 'Build\A4-TypedNativeImports'
$out=Join-Path $build 'TypedNativeImports.exe'
function Assert-True([bool]$ok,[string]$message){if(-not $ok){throw $message}}
function U16([byte[]]$b,[int]$o){if($o -lt 0 -or $o+2 -gt $b.Length){throw 'U16 OOB'};return [BitConverter]::ToUInt16($b,$o)}
function U32([byte[]]$b,[int]$o){if($o -lt 0 -or $o+4 -gt $b.Length){throw 'U32 OOB'};return [BitConverter]::ToUInt32($b,$o)}
function U64([byte[]]$b,[int]$o){if($o -lt 0 -or $o+8 -gt $b.Length){throw 'U64 OOB'};return [BitConverter]::ToUInt64($b,$o)}
function RvaOffset([UInt64]$r,[UInt64]$n,[object[]]$ss,[int]$length){foreach($x in $ss){$st=[UInt64]$x.Rva;$end=$st+[UInt64]$x.RawSize;if($r -ge $st -and $r+$n -le $end){$o=[UInt64]$x.RawPointer+$r-$st;if($o+$n -gt [UInt64]$length){throw 'RVA past EOF'};return [int]$o}};throw ("Unmapped RVA 0x{0:X8}" -f $r)}
function ReadZ([UInt64]$r,[object[]]$ss,[byte[]]$b){$o=RvaOffset $r 1 $ss $b.Length;$limit=$b.Length;foreach($x in $ss){if($r -ge [UInt64]$x.Rva -and $r -lt ([UInt64]$x.Rva+[UInt64]$x.RawSize)){$limit=[int]([UInt64]$x.RawPointer+[UInt64]$x.RawSize);break}};$sb=[Text.StringBuilder]::new();for($i=$o;$i -lt $limit;$i++){if($b[$i] -eq 0){return $sb.ToString()};if($b[$i] -gt 127){throw 'Non-ASCII import string'};$null=$sb.Append([char]$b[$i])};throw 'Unterminated import name'}
foreach($p in @($compiler,$verifier,$manifestPath,$fixture,$badType,$badName)){Assert-True (Test-Path -LiteralPath $p -PathType Leaf) "Missing test input $p"}
New-Item -ItemType Directory -Path $build -Force|Out-Null
$m=Get-Content -Raw -Encoding UTF8 $manifestPath|ConvertFrom-Json
Assert-True ($m.schema -ceq 'sharnou.native.win64-imports.v1' -and @($m.imports).Count -eq 4 -and @($m.allowedModules).Count -eq 1 -and $m.allowedModules[0] -ceq 'KERNEL32.dll') 'Manifest allow-list/count mismatch.'
if(Test-Path $out){Remove-Item $out -Force}
& $compiler -Source $fixture -Output $out
$compilerSucceeded=$?
if(-not $compilerSucceeded -or -not(Test-Path $out -PathType Leaf)){throw 'Stage0 failed to emit positive native-import executable.'}
& $verifier -Path $out
$verifierSucceeded=$?
if(-not $verifierSucceeded){throw 'Repository PE verifier rejected typed-native-import executable.'}
$lines=@(& $out 2>&1);$runtimeExit=$LASTEXITCODE
$values=@($lines|ForEach-Object{([string]$_).Trim()}|Where-Object{$_ -ne ''})
Assert-True ($runtimeExit -eq 0 -and $values.Count -eq 3) 'Generated PE did not return three successful runtime values.'
$a=0;$b=0;$c=0
Assert-True ([int]::TryParse($values[0],[ref]$a) -and $a -gt 0) 'GetProcessId(GetCurrentProcess()) failed.'
Assert-True ([int]::TryParse($values[1],[ref]$b) -and $b -gt 0 -and $a -eq $b) 'Full-width HANDLE was not preserved across the typed import boundary.'
Assert-True ([int]::TryParse($values[2],[ref]$c) -and $c -in @(0,1)) 'BOOL return is outside 0/1.'

foreach($case in @([pscustomobject]@{Path=$badType;Out=(Join-Path $build 'bad-type.exe')},[pscustomobject]@{Path=$badName;Out=(Join-Path $build 'bad-name.exe')})){
 if(Test-Path $case.Out){Remove-Item $case.Out -Force}
 $failed=$false;try{& $compiler -Source $case.Path -Output $case.Out;if($LASTEXITCODE -ne 0){$failed=$true}}catch{$failed=$true}
 Assert-True $failed "Invalid source compiled: $($case.Path)"
 Assert-True (-not(Test-Path $case.Out -PathType Leaf)) "Invalid source produced output: $($case.Path)"
}

# Independent parsing of the final PE32+ import directory.
$image=[IO.File]::ReadAllBytes($out);Assert-True ($image.Length -ge 0x400 -and $image[0] -eq 0x4D -and $image[1] -eq 0x5A) 'Missing PE MZ header.'
$pe=[int](U32 $image 0x3C);Assert-True ((U16 $image ($pe+4)) -eq 0x8664) 'PE machine is not AMD64.'
$sc=[int](U16 $image ($pe+6));$opt=$pe+24;$opSize=[int](U16 $image ($pe+20));$sections=[System.Collections.Generic.List[object]]::new()
for($i=0;$i -lt $sc;$i++){$h=$opt+$opSize+40*$i;$sections.Add([pscustomobject]@{Rva=[UInt64](U32 $image ($h+12));RawSize=[UInt64](U32 $image ($h+16));RawPointer=[UInt64](U32 $image ($h+20))})}
$importRva=[UInt64](U32 $image ($opt+120));$importSize=[UInt64](U32 $image ($opt+124))
Assert-True ($importRva -gt 0 -and $importSize -ge 20) 'Final image has no import directory.'
$importOffset=RvaOffset $importRva $importSize $sections.ToArray() $image.Length
$identities=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase);$dlls=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
$foundTerminator=$false
for($di=0;$di -lt 16;$di++){
 $d=$importOffset+20*$di;Assert-True ($d+20 -le $importOffset+$importSize) 'Import descriptor outside directory bounds.'
 $oft=[UInt64](U32 $image $d);$nameRva=[UInt64](U32 $image ($d+12));$firstThunk=[UInt64](U32 $image ($d+16))
 if($oft -eq 0 -and $nameRva -eq 0 -and $firstThunk -eq 0){$foundTerminator=$true;break}
 Assert-True ($oft -ne 0 -and $nameRva -ne 0 -and $firstThunk -ne 0) 'Incomplete import descriptor.'
 $dll=ReadZ $nameRva $sections.ToArray() $image;$null=$dlls.Add($dll);$lookupEnded=$false
 for($ti=0;$ti -lt 128;$ti++){$to=RvaOffset ($oft+[UInt64](8*$ti)) 8 $sections.ToArray() $image.Length;$th=U64 $image $to;if($th -eq 0){$lookupEnded=$true;break};Assert-True ($th -le [UInt32]::MaxValue) 'Ordinal imports are not in A4 subset.';$api=ReadZ ($th+2) $sections.ToArray() $image;$null=$identities.Add($dll+'!'+$api)}
 Assert-True $lookupEnded "Unterminated lookup table for $dll."
}
Assert-True $foundTerminator 'Import descriptor table is not terminated.'
foreach($id in @('KERNEL32.dll!GetCurrentProcess','KERNEL32.dll!GetProcessId','KERNEL32.dll!GetCurrentProcessId','KERNEL32.dll!IsProcessorFeaturePresent')){Assert-True $identities.Contains($id) "Final PE table missing $id"}
foreach($bad in @('WS2_32.dll','Secur32.dll','Crypt32.dll')){Assert-True (-not $dlls.Contains($bad)) "Unexpected network/TLS module $bad"}
foreach($bad in @('WSAStartup','GetAddrInfoW','socket','connect','send','recv','AcquireCredentialsHandleW','InitializeSecurityContextW','CertGetCertificateChain')){Assert-True (@($identities|Where-Object{$_ -match ('!'+[regex]::Escape($bad)+'$')}).Count -eq 0) "Unexpected API $bad"}
$report=[ordered]@{schema='sharnou-a4-typed-native-imports-evidence/1';source_head_sha=(git -C $root rev-parse HEAD).Trim();compiler_sha256=(Get-FileHash $compiler -Algorithm SHA256).Hash.ToLowerInvariant();verifier_sha256=(Get-FileHash $verifier -Algorithm SHA256).Hash.ToLowerInvariant();executable_sha256=(Get-FileHash $out -Algorithm SHA256).Hash.ToLowerInvariant();runtime_exit_code=$runtimeExit;runtime_stdout=$values;process_id_from_handle=$a;current_process_id=$b;processor_feature_result=$c;negative_compile_cases=2;final_import_directory_independently_parsed=$true;final_import_identities=@($identities|Sort-Object)}
[IO.File]::WriteAllText((Join-Path $build 'a4-typed-native-imports-evidence.json'),($report|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
Write-Host 'PASS: typed native imports execute from a Sharnou-generated Windows PE.' -ForegroundColor Green
Write-Host 'PASS: full-width HANDLE round trip, DWORD result and BOOL result.' -ForegroundColor Green
Write-Host 'PASS: pointer/scalar mismatch and unregistered import fail before PE emission.' -ForegroundColor Green
Write-Host 'PASS: final PE import directory independently confirms the four exact KERNEL32 bindings.' -ForegroundColor Green
Write-Host 'PASS: no networking, TLS or certificate imports.' -ForegroundColor Green
