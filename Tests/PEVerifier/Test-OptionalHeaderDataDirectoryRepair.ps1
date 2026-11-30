[CmdletBinding()]
param()
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$compiler = Join-Path $root 'Stage0\SharnouCompiler.ps1'
$verifier = Join-Path $root 'Tools\SharnouPEVerify.ps1'
$fixture = Join-Path $root 'Examples\ControlFlow\ComparisonPrecedence.sharnou'
$outDir = Join-Path $root 'Build\CA491VerifierRepair'
if (Test-Path $outDir) { Remove-Item $outDir -Recurse -Force }
New-Item -ItemType Directory -Path $outDir -Force | Out-Null
function Read16([byte[]]$b,[int]$o) { [BitConverter]::ToUInt16($b,$o) }
function Read32([byte[]]$b,[int]$o) { [BitConverter]::ToUInt32($b,$o) }
function Write16([byte[]]$b,[int]$o,[UInt16]$v) { [Buffer]::BlockCopy([BitConverter]::GetBytes($v),0,$b,$o,2) }
function Write32([byte[]]$b,[int]$o,[UInt32]$v) { [Buffer]::BlockCopy([BitConverter]::GetBytes($v),0,$b,$o,4) }
function Verify([string]$p) {
    try { $null = @(& $verifier -Path $p 2>&1); return [pscustomobject]@{Ok=$true;Error=''} }
    catch { return [pscustomobject]@{Ok=$false;Error=[string]$_.Exception.Message} }
}
& $compiler -Source $fixture -Output (Join-Path $outDir 'baseline.exe')
$basePath=Join-Path $outDir 'baseline.exe'
$base=[IO.File]::ReadAllBytes($basePath)
$pe=[int](Read32 $base 0x3c); $opt=$pe+24; $optSize=[int](Read16 $base ($pe+20))
if ((Read16 $base $opt) -ne 0x20b -or $optSize -lt 240) { throw 'CA-4.9.1 fixture is not a complete PE32+ image.' }
$dirs=$opt+112
$cases=New-Object 'System.Collections.Generic.List[object]'
function Case([string]$name,[byte[]]$bytes,[bool]$accept,[string]$diagnostic) {
    $p=Join-Path $outDir ($name+'.exe'); [IO.File]::WriteAllBytes($p,$bytes)
    $r=Verify $p
    if ($r.Ok -ne $accept) { throw "CA-4.9.1 $name acceptance mismatch: $($r.Error)" }
    if (-not $accept -and -not $r.Error.Contains($diagnostic)) { throw "CA-4.9.1 $name diagnostic mismatch: $($r.Error)" }
    $cases.Add([pscustomobject]@{name=$name;expected_accept=$accept;actual_accept=$r.Ok;expected_diagnostic=$diagnostic;actual_diagnostic=$r.Error;sha256=(Get-FileHash $p -Algorithm SHA256).Hash.ToLowerInvariant()})
    Write-Host "CA-4.9.1 PASS: $name"
}
$r=Verify $basePath
if (-not $r.Ok) { throw "Clean Stage0 baseline rejected: $($r.Error)" }
$cases.Add([pscustomobject]@{name='Clean-Stage0-Baseline';expected_accept=$true;actual_accept=$true;expected_diagnostic='';actual_diagnostic='';sha256=(Get-FileHash $basePath -Algorithm SHA256).Hash.ToLowerInvariant()})
$b=[byte[]]::new($base.Length); [Buffer]::BlockCopy($base,0,$b,0,$base.Length)
Write32 $b ($opt+108) ([UInt32]17)
Case 'Count-Exceeds-Physical-Slots' $b $false 'NumberOfRvaAndSizes exceeds complete data-directory slots'
$b=[byte[]]::new($base.Length); [Buffer]::BlockCopy($base,0,$b,0,$base.Length)
Write32 $b ($dirs+7*8) ([UInt32]0x1000); Write32 $b ($dirs+7*8+4) ([UInt32]4)
Case 'Reserved-Architecture-Nonzero' $b $false "Reserved PE data-directory entry 'Architecture' must be zero."
$b=[byte[]]::new($base.Length); [Buffer]::BlockCopy($base,0,$b,0,$base.Length)
Write32 $b ($dirs+15*8) ([UInt32]0x1000); Write32 $b ($dirs+15*8+4) ([UInt32]4)
Case 'Reserved-Entry-Nonzero' $b $false "Reserved PE data-directory entry 'Reserved' must be zero."
$b=[byte[]]::new($base.Length); [Buffer]::BlockCopy($base,0,$b,0,$base.Length)
Write32 $b ($dirs+8*8) ([UInt32]0x2000); Write32 $b ($dirs+8*8+4) ([UInt32]1)
Case 'GlobalPointer-Nonzero-Size' $b $false 'GlobalPointer data-directory Size must be zero.'
$b=[byte[]]::new($base.Length); [Buffer]::BlockCopy($base,0,$b,0,$base.Length)
Write32 $b ($dirs+2*8) ([UInt32]0x1000); Write32 $b ($dirs+2*8+4) ([UInt32]1)
Case 'Unsupported-Resource-Directory' $b $false "Stage0 PE profile does not support nonzero 'Resource' data directory."
$b=[byte[]]::new($base.Length); [Buffer]::BlockCopy($base,0,$b,0,$base.Length)
Write32 $b ($dirs+0*8) ([UInt32]0x1000); Write32 $b ($dirs+0*8+4) ([UInt32]1)
Case 'Export-Range-Unsupported' $b $false "Stage0 PE profile does not support nonzero 'Export' data directory."
$b=[byte[]]::new($base.Length); [Buffer]::BlockCopy($base,0,$b,0,$base.Length)
Write32 $b ($dirs+1*8+4) ([UInt32]0)
Case 'Import-Half-Zero' $b $false "PE data-directory entry 'Import' has a half-zero address/size pair."
$b=[byte[]]::new($base.Length); [Buffer]::BlockCopy($base,0,$b,0,$base.Length)
Write32 $b ($dirs+3*8) ([UInt32]0xfffffff0); Write32 $b ($dirs+3*8+4) ([UInt32]0x40)
Case 'Exception-RVA-Wrap' $b $false 'Exception directory RVA range overflows or exceeds SizeOfImage.'
$b=[byte[]]::new($base.Length); [Buffer]::BlockCopy($base,0,$b,0,$base.Length)
Write32 $b ($dirs+3*8) ([UInt32]0x6ff8); Write32 $b ($dirs+3*8+4) ([UInt32]0x40)
Case 'Exception-Crosses-SizeOfImage' $b $false 'Exception directory RVA range overflows or exceeds SizeOfImage.'
$b=[byte[]]::new($base.Length); [Buffer]::BlockCopy($base,0,$b,0,$base.Length)
Write32 $b ($dirs+8*8) ([UInt32]0x2000)
Case 'GlobalPointer-Valid-RVA-Zero-Size' $b $true ''
$securityOffset=[UInt64]([Math]::Ceiling([double]($base.Length+0x100)/8.0)*8.0)
$extended=[byte[]]::new([int]($securityOffset+16)); [Buffer]::BlockCopy($base,0,$extended,0,$base.Length)
Write32 $extended ([int]$securityOffset) ([UInt32]16); Write16 $extended ([int]$securityOffset+4) ([UInt16]0x0200); Write16 $extended ([int]$securityOffset+6) ([UInt16]2)
[Buffer]::BlockCopy([Text.Encoding]::ASCII.GetBytes('SHARNOU!!'),0,$extended,[int]$securityOffset+8,8)
Write32 $extended ($dirs+4*8) ([UInt32]$securityOffset); Write32 $extended ($dirs+4*8+4) ([UInt32]16)
Case 'Security-Valid-Bounded-Certificate' $extended $true ''
$b=[byte[]]::new($base.Length); [Buffer]::BlockCopy($base,0,$b,0,$base.Length)
Write32 $b ($dirs+4*8) ([UInt32]0xfffffff8); Write32 $b ($dirs+4*8+4) ([UInt32]16)
Case 'Security-File-Offset-Out-Of-File' $b $false 'Security directory file-offset range exceeds file bounds.'
$b=[byte[]]::new($base.Length); [Buffer]::BlockCopy($base,0,$b,0,$base.Length)
Write32 $b ($dirs+4*8) ([UInt32]0x1000); Write32 $b ($dirs+4*8+4) ([UInt32]0x10000000)
Case 'Security-File-Offset-Overflow' $b $false 'Security directory file-offset range exceeds file bounds.'
$report=[pscustomobject]@{schema='ca4-9-1-verifier-repair.v1';repository='Sharnou/Sharnou-Compiler';cases=$cases.ToArray();case_count=$cases.Count;disposition='PASS'}
$reportPath=Join-Path $outDir 'ca4-9-1-verifier-repair.v1.json'
$report | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $reportPath -Encoding UTF8
Write-Host "CA-4.9.1 PASS: $($cases.Count) verifier repair cases."
