[CmdletBinding()]
param([int]$TimeoutSeconds = 180)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
if ($TimeoutSeconds -lt 30 -or $TimeoutSeconds -gt 600) { throw 'TimeoutSeconds must be between 30 and 600.' }

$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$compiler = Join-Path $root 'Stage0\SharnouCompiler.ps1'
$verifier = Join-Path $root 'Tools\SharnouPEVerify.ps1'
$powershell = Join-Path $PSHOME 'powershell.exe'
$build = Join-Path $root 'Build\CA212'
New-Item -ItemType Directory -Path $build -Force | Out-Null
$script:Checks = 0
$script:Failures = New-Object 'System.Collections.Generic.List[string]'
$script:Results = New-Object 'System.Collections.Generic.List[object]'

function Assert-CA212 {
    param([bool]$Condition,[string]$Name,[string]$Detail)
    $script:Checks++
    if ($Condition) { Write-Host ("PASS: " + $Name) }
    else { $script:Failures.Add($Name + ': ' + $Detail); Write-Host ("FAIL: " + $Name + ' - ' + $Detail) }
}
function Invoke-Child {
    param([string]$Name,[string[]]$Arguments,[int]$Timeout=$TimeoutSeconds)
    $out = Join-Path $build ($Name + '.stdout.txt')
    $err = Join-Path $build ($Name + '.stderr.txt')
    foreach ($p in @($out,$err)) { if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force } }
    $p = Start-Process -FilePath $powershell -ArgumentList (($Arguments | ForEach-Object { '"' + ([string]$_).Replace('"','\"') + '"' }) -join ' ') -WorkingDirectory $root -RedirectStandardOutput $out -RedirectStandardError $err -PassThru -WindowStyle Hidden
    $done = $p.WaitForExit($Timeout * 1000)
    if (-not $done) { try { $p.Kill() } catch {}; try { $null=$p.WaitForExit(10000) } catch {} }
    $code = if ($done) { [int]$p.ExitCode } else { $null }
    return [pscustomobject]@{ exit_code=$code; timed_out=(-not $done); stdout=$(if(Test-Path $out){[IO.File]::ReadAllText($out)}else{''}); stderr=$(if(Test-Path $err){[IO.File]::ReadAllText($err)}else{''}) }
}
function Write-Source {
    param([string]$Path,[string]$Text)
    [IO.File]::WriteAllText($Path,$Text,(New-Object System.Text.UTF8Encoding($false)))
}
function Invoke-CompileAndVerify {
    param([string]$Name,[string]$SourcePath,[bool]$ExpectSuccess)
    $exe = Join-Path $build ($Name + '.exe')
    if (Test-Path $exe) { Remove-Item $exe -Force }
    $compile = Invoke-Child -Name ($Name + '.compile') -Arguments @('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$compiler,'-Source',$SourcePath,'-Output',$exe)
    $exists = Test-Path -LiteralPath $exe -PathType Leaf
    if ($ExpectSuccess) {
        $verify = $null
        if ($compile.exit_code -eq 0 -and -not $compile.timed_out -and $exists) {
            $verify = Invoke-Child -Name ($Name + '.verify') -Arguments @('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$verifier,'-Path',$exe)
        }
        $passed = ($compile.exit_code -eq 0 -and -not $compile.timed_out -and $exists -and $null -ne $verify -and $verify.exit_code -eq 0 -and -not $verify.timed_out)
    } else {
        $repeat = Invoke-Child -Name ($Name + '.repeat') -Arguments @('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$compiler,'-Source',$SourcePath,'-Output',$exe)
        $cleanDiagnostic = ($compile.stderr -match '(?m)^Sharnou compiler error: [^\r\n]+\r?\n?}

try {
    if (-not (Test-Path $compiler -PathType Leaf) -or -not (Test-Path $verifier -PathType Leaf)) { throw 'Compiler or independent PE verifier is missing.' }

    foreach ($count in @(64,1024,4096)) {
        $dir = Join-Path $build ('linear-' + $count)
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        for ($i=0; $i -lt $count; $i++) {
            $next = if ($i -eq ($count - 1)) { '' } else { 'import "m' + ($i + 1) + '.sharnou";' }
            Write-Source -Path (Join-Path $dir ('m' + $i + '.sharnou')) -Text $next
        }
        $rootSource = Join-Path $dir 'root.sharnou'
        Write-Source -Path $rootSource -Text ('import "m0.sharnou";' + [Environment]::NewLine + 'print(1);')
        Invoke-CompileAndVerify -Name ('linear-' + $count) -SourcePath $rootSource -ExpectSuccess $true
    }

    $dag = Join-Path $build 'diamond'
    New-Item -ItemType Directory -Path $dag -Force | Out-Null
    Write-Source (Join-Path $dag 'leaf.sharnou') ''
    Write-Source (Join-Path $dag 'left.sharnou') 'import "leaf.sharnou";'
    Write-Source (Join-Path $dag 'right.sharnou') 'import "leaf.sharnou";'
    Write-Source (Join-Path $dag 'root.sharnou') ('import "left.sharnou";' + [Environment]::NewLine + 'import "right.sharnou";' + [Environment]::NewLine + 'import "./left.sharnou";' + [Environment]::NewLine + 'print(1);')
    Invoke-CompileAndVerify -Name 'diamond-duplicate-path-alias' -SourcePath (Join-Path $dag 'root.sharnou') -ExpectSuccess $true

    $missing = Join-Path $build 'missing-import.sharnou'
    Write-Source $missing 'import "does-not-exist.sharnou";'
    Invoke-CompileAndVerify -Name 'missing-import-nonzero-no-output' -SourcePath $missing -ExpectSuccess $false

    $samePath = Join-Path $build 'source-output-collision.sharnou'
    Write-Source $samePath 'print(1);'
    $sourceHashBefore = (Get-FileHash -LiteralPath $samePath -Algorithm SHA256).Hash
    $samePathResult = Invoke-Child -Name 'source-output-collision' -Arguments @('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$compiler,'-Source',$samePath,'-Output',$samePath)
    $samePathRepeat = Invoke-Child -Name 'source-output-collision.repeat' -Arguments @('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$compiler,'-Source',$samePath,'-Output',$samePath)
    $sourceExists = Test-Path -LiteralPath $samePath -PathType Leaf
    $sourceHashAfter = if ($sourceExists) { (Get-FileHash -LiteralPath $samePath -Algorithm SHA256).Hash } else { $null }
    $collisionDiagnosticClean = ($samePathResult.stderr -match '(?m)^Sharnou compiler error: [^\r\n]+\r?\n?
    $cycle = Join-Path $build 'cycle'
    New-Item -ItemType Directory -Path $cycle -Force | Out-Null
    Write-Source (Join-Path $cycle 'a.sharnou') 'import "b.sharnou";'
    Write-Source (Join-Path $cycle 'b.sharnou') 'import "a.sharnou";'
    Invoke-CompileAndVerify -Name 'cycle-nonzero-no-output' -SourcePath (Join-Path $cycle 'a.sharnou') -ExpectSuccess $false

    $report = [ordered]@{ schema_version=1; milestone='CA-2.1.2.1'; checks=$script:Checks; passed=($script:Failures.Count -eq 0); failures=$script:Failures.ToArray(); results=$script:Results.ToArray(); frozen_83_case_reference_modified=$false }
    $json = $report | ConvertTo-Json -Depth 8
    [IO.File]::WriteAllText((Join-Path $build 'ca212-report.json'),$json,(New-Object System.Text.UTF8Encoding($false)))
    Write-Host ("CA-2.1.2: {0}/{1} checks passed." -f ($script:Checks-$script:Failures.Count),$script:Checks)
    if ($script:Failures.Count -gt 0) { throw ($script:Failures -join [Environment]::NewLine) }
} catch {
    Write-Error $_
    exit 1
}
 -and
            $compile.stderr -notmatch '(?i)CategoryInfo|FullyQualifiedErrorId|At [^\r\n]+\.ps1:|\+\s+CategoryInfo')
        $diagnosticDeterministic = ($compile.stderr -ceq $repeat.stderr)
        $passed = ($compile.exit_code -ne 0 -and $null -ne $compile.exit_code -and -not $compile.timed_out -and
            -not $exists -and $compile.stderr -match '(?i)Sharnou compiler error:' -and
            $cleanDiagnostic -and $diagnosticDeterministic -and $repeat.exit_code -ne 0 -and
            -not $repeat.timed_out -and -not (Test-Path -LiteralPath $exe -PathType Leaf))
    }
    Assert-CA212 -Condition $passed -Name $Name -Detail ("exit={0}; repeat_exit={1}; timeout={2}; output={3}; clean_diagnostic={4}; deterministic={5}; stderr={6}" -f $compile.exit_code,$repeat.exit_code,$compile.timed_out,$exists,$cleanDiagnostic,$diagnosticDeterministic,$compile.stderr)
    $script:Results.Add([pscustomobject]@{name=$Name;passed=$passed;exit_code=$compile.exit_code;repeat_exit_code=$(if($ExpectSuccess){$null}else{$repeat.exit_code});timed_out=$compile.timed_out;output_exists=$exists;stderr=$compile.stderr})
}

try {
    if (-not (Test-Path $compiler -PathType Leaf) -or -not (Test-Path $verifier -PathType Leaf)) { throw 'Compiler or independent PE verifier is missing.' }

    foreach ($count in @(64,1024,4096)) {
        $dir = Join-Path $build ('linear-' + $count)
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        for ($i=0; $i -lt $count; $i++) {
            $next = if ($i -eq ($count - 1)) { '' } else { 'import "m' + ($i + 1) + '.sharnou";' }
            Write-Source -Path (Join-Path $dir ('m' + $i + '.sharnou')) -Text $next
        }
        $rootSource = Join-Path $dir 'root.sharnou'
        Write-Source -Path $rootSource -Text ('import "m0.sharnou";' + [Environment]::NewLine + 'print(1);')
        Invoke-CompileAndVerify -Name ('linear-' + $count) -SourcePath $rootSource -ExpectSuccess $true
    }

    $dag = Join-Path $build 'diamond'
    New-Item -ItemType Directory -Path $dag -Force | Out-Null
    Write-Source (Join-Path $dag 'leaf.sharnou') ''
    Write-Source (Join-Path $dag 'left.sharnou') 'import "leaf.sharnou";'
    Write-Source (Join-Path $dag 'right.sharnou') 'import "leaf.sharnou";'
    Write-Source (Join-Path $dag 'root.sharnou') ('import "left.sharnou";' + [Environment]::NewLine + 'import "right.sharnou";' + [Environment]::NewLine + 'import "./left.sharnou";' + [Environment]::NewLine + 'print(1);')
    Invoke-CompileAndVerify -Name 'diamond-duplicate-path-alias' -SourcePath (Join-Path $dag 'root.sharnou') -ExpectSuccess $true

    $missing = Join-Path $build 'missing-import.sharnou'
    Write-Source $missing 'import "does-not-exist.sharnou";'
    Invoke-CompileAndVerify -Name 'missing-import-nonzero-no-output' -SourcePath $missing -ExpectSuccess $false

    $samePath = Join-Path $build 'source-output-collision.sharnou'
    Write-Source $samePath 'print(1);'
    $samePathResult = Invoke-Child -Name 'source-output-collision' -Arguments @('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$compiler,'-Source',$samePath,'-Output',$samePath)
    $sourcePreserved = Test-Path -LiteralPath $samePath -PathType Leaf
    $collisionRejected = ($samePathResult.exit_code -ne 0 -and $null -ne $samePathResult.exit_code -and -not $samePathResult.timed_out -and $samePathResult.stderr -match '(?i)Sharnou compiler error:')
    Assert-CA212 -Condition ($collisionRejected -and $sourcePreserved) -Name 'source-output-collision-preserves-source' -Detail ("exit={0}; preserved={1}; stderr={2}" -f $samePathResult.exit_code,$sourcePreserved,$samePathResult.stderr)
    $script:Results.Add([pscustomobject]@{name='source-output-collision-preserves-source';passed=($collisionRejected -and $sourcePreserved);exit_code=$samePathResult.exit_code;timed_out=$samePathResult.timed_out;output_exists=$sourcePreserved;stderr=$samePathResult.stderr})

    $cycle = Join-Path $build 'cycle'
    New-Item -ItemType Directory -Path $cycle -Force | Out-Null
    Write-Source (Join-Path $cycle 'a.sharnou') 'import "b.sharnou";'
    Write-Source (Join-Path $cycle 'b.sharnou') 'import "a.sharnou";'
    Invoke-CompileAndVerify -Name 'cycle-nonzero-no-output' -SourcePath (Join-Path $cycle 'a.sharnou') -ExpectSuccess $false

    $report = [ordered]@{ schema_version=1; milestone='CA-2.1.2'; checks=$script:Checks; passed=($script:Failures.Count -eq 0); failures=$script:Failures.ToArray(); results=$script:Results.ToArray(); frozen_83_case_reference_modified=$false }
    $json = $report | ConvertTo-Json -Depth 8
    [IO.File]::WriteAllText((Join-Path $build 'ca212-report.json'),$json,(New-Object System.Text.UTF8Encoding($false)))
    Write-Host ("CA-2.1.2: {0}/{1} checks passed." -f ($script:Checks-$script:Failures.Count),$script:Checks)
    if ($script:Failures.Count -gt 0) { throw ($script:Failures -join [Environment]::NewLine) }
} catch {
    Write-Error $_
    exit 1
}
 -and
        $samePathResult.stderr -notmatch '(?i)CategoryInfo|FullyQualifiedErrorId|At [^\r\n]+\.ps1:|\+\s+CategoryInfo')
    $collisionRejected = ($samePathResult.exit_code -ne 0 -and $null -ne $samePathResult.exit_code -and
        -not $samePathResult.timed_out -and $samePathRepeat.exit_code -ne 0 -and -not $samePathRepeat.timed_out -and
        $samePathResult.stderr -ceq $samePathRepeat.stderr -and $collisionDiagnosticClean)
    $sourcePreserved = ($sourceExists -and $sourceHashBefore -ceq $sourceHashAfter)
    Assert-CA212 -Condition ($collisionRejected -and $sourcePreserved) -Name 'source-output-collision-preserves-source-hash' -Detail ("exit={0}; repeat_exit={1}; source_exists={2}; hash_before={3}; hash_after={4}; clean={5}; stderr={6}" -f $samePathResult.exit_code,$samePathRepeat.exit_code,$sourceExists,$sourceHashBefore,$sourceHashAfter,$collisionDiagnosticClean,$samePathResult.stderr)
    $script:Results.Add([pscustomobject]@{name='source-output-collision-preserves-source-hash';passed=($collisionRejected -and $sourcePreserved);exit_code=$samePathResult.exit_code;repeat_exit_code=$samePathRepeat.exit_code;timed_out=$samePathResult.timed_out;source_exists=$sourceExists;source_sha256_before=$sourceHashBefore;source_sha256_after=$sourceHashAfter;stderr=$samePathResult.stderr})

    $cycle = Join-Path $build 'cycle'
    New-Item -ItemType Directory -Path $cycle -Force | Out-Null
    Write-Source (Join-Path $cycle 'a.sharnou') 'import "b.sharnou";'
    Write-Source (Join-Path $cycle 'b.sharnou') 'import "a.sharnou";'
    Invoke-CompileAndVerify -Name 'cycle-nonzero-no-output' -SourcePath (Join-Path $cycle 'a.sharnou') -ExpectSuccess $false

    $report = [ordered]@{ schema_version=1; milestone='CA-2.1.2'; checks=$script:Checks; passed=($script:Failures.Count -eq 0); failures=$script:Failures.ToArray(); results=$script:Results.ToArray(); frozen_83_case_reference_modified=$false }
    $json = $report | ConvertTo-Json -Depth 8
    [IO.File]::WriteAllText((Join-Path $build 'ca212-report.json'),$json,(New-Object System.Text.UTF8Encoding($false)))
    Write-Host ("CA-2.1.2: {0}/{1} checks passed." -f ($script:Checks-$script:Failures.Count),$script:Checks)
    if ($script:Failures.Count -gt 0) { throw ($script:Failures -join [Environment]::NewLine) }
} catch {
    Write-Error $_
    exit 1
}
 -and
            $compile.stderr -notmatch '(?i)CategoryInfo|FullyQualifiedErrorId|At [^\r\n]+\.ps1:|\+\s+CategoryInfo')
        $diagnosticDeterministic = ($compile.stderr -ceq $repeat.stderr)
        $passed = ($compile.exit_code -ne 0 -and $null -ne $compile.exit_code -and -not $compile.timed_out -and
            -not $exists -and $compile.stderr -match '(?i)Sharnou compiler error:' -and
            $cleanDiagnostic -and $diagnosticDeterministic -and $repeat.exit_code -ne 0 -and
            -not $repeat.timed_out -and -not (Test-Path -LiteralPath $exe -PathType Leaf))
    }
    Assert-CA212 -Condition $passed -Name $Name -Detail ("exit={0}; repeat_exit={1}; timeout={2}; output={3}; clean_diagnostic={4}; deterministic={5}; stderr={6}" -f $compile.exit_code,$repeat.exit_code,$compile.timed_out,$exists,$cleanDiagnostic,$diagnosticDeterministic,$compile.stderr)
    $script:Results.Add([pscustomobject]@{name=$Name;passed=$passed;exit_code=$compile.exit_code;repeat_exit_code=$(if($ExpectSuccess){$null}else{$repeat.exit_code});timed_out=$compile.timed_out;output_exists=$exists;stderr=$compile.stderr})
}

try {
    if (-not (Test-Path $compiler -PathType Leaf) -or -not (Test-Path $verifier -PathType Leaf)) { throw 'Compiler or independent PE verifier is missing.' }

    foreach ($count in @(64,1024,4096)) {
        $dir = Join-Path $build ('linear-' + $count)
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        for ($i=0; $i -lt $count; $i++) {
            $next = if ($i -eq ($count - 1)) { '' } else { 'import "m' + ($i + 1) + '.sharnou";' }
            Write-Source -Path (Join-Path $dir ('m' + $i + '.sharnou')) -Text $next
        }
        $rootSource = Join-Path $dir 'root.sharnou'
        Write-Source -Path $rootSource -Text ('import "m0.sharnou";' + [Environment]::NewLine + 'print(1);')
        Invoke-CompileAndVerify -Name ('linear-' + $count) -SourcePath $rootSource -ExpectSuccess $true
    }

    $dag = Join-Path $build 'diamond'
    New-Item -ItemType Directory -Path $dag -Force | Out-Null
    Write-Source (Join-Path $dag 'leaf.sharnou') ''
    Write-Source (Join-Path $dag 'left.sharnou') 'import "leaf.sharnou";'
    Write-Source (Join-Path $dag 'right.sharnou') 'import "leaf.sharnou";'
    Write-Source (Join-Path $dag 'root.sharnou') ('import "left.sharnou";' + [Environment]::NewLine + 'import "right.sharnou";' + [Environment]::NewLine + 'import "./left.sharnou";' + [Environment]::NewLine + 'print(1);')
    Invoke-CompileAndVerify -Name 'diamond-duplicate-path-alias' -SourcePath (Join-Path $dag 'root.sharnou') -ExpectSuccess $true

    $missing = Join-Path $build 'missing-import.sharnou'
    Write-Source $missing 'import "does-not-exist.sharnou";'
    Invoke-CompileAndVerify -Name 'missing-import-nonzero-no-output' -SourcePath $missing -ExpectSuccess $false

    $samePath = Join-Path $build 'source-output-collision.sharnou'
    Write-Source $samePath 'print(1);'
    $samePathResult = Invoke-Child -Name 'source-output-collision' -Arguments @('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$compiler,'-Source',$samePath,'-Output',$samePath)
    $sourcePreserved = Test-Path -LiteralPath $samePath -PathType Leaf
    $collisionRejected = ($samePathResult.exit_code -ne 0 -and $null -ne $samePathResult.exit_code -and -not $samePathResult.timed_out -and $samePathResult.stderr -match '(?i)Sharnou compiler error:')
    Assert-CA212 -Condition ($collisionRejected -and $sourcePreserved) -Name 'source-output-collision-preserves-source' -Detail ("exit={0}; preserved={1}; stderr={2}" -f $samePathResult.exit_code,$sourcePreserved,$samePathResult.stderr)
    $script:Results.Add([pscustomobject]@{name='source-output-collision-preserves-source';passed=($collisionRejected -and $sourcePreserved);exit_code=$samePathResult.exit_code;timed_out=$samePathResult.timed_out;output_exists=$sourcePreserved;stderr=$samePathResult.stderr})

    $cycle = Join-Path $build 'cycle'
    New-Item -ItemType Directory -Path $cycle -Force | Out-Null
    Write-Source (Join-Path $cycle 'a.sharnou') 'import "b.sharnou";'
    Write-Source (Join-Path $cycle 'b.sharnou') 'import "a.sharnou";'
    Invoke-CompileAndVerify -Name 'cycle-nonzero-no-output' -SourcePath (Join-Path $cycle 'a.sharnou') -ExpectSuccess $false

    $report = [ordered]@{ schema_version=1; milestone='CA-2.1.2'; checks=$script:Checks; passed=($script:Failures.Count -eq 0); failures=$script:Failures.ToArray(); results=$script:Results.ToArray(); frozen_83_case_reference_modified=$false }
    $json = $report | ConvertTo-Json -Depth 8
    [IO.File]::WriteAllText((Join-Path $build 'ca212-report.json'),$json,(New-Object System.Text.UTF8Encoding($false)))
    Write-Host ("CA-2.1.2: {0}/{1} checks passed." -f ($script:Checks-$script:Failures.Count),$script:Checks)
    if ($script:Failures.Count -gt 0) { throw ($script:Failures -join [Environment]::NewLine) }
} catch {
    Write-Error $_
    exit 1
}
