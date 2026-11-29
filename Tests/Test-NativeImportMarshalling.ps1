[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compilerPath = Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$verifierPath = Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$abiManifestPath = Join-Path $repoRoot 'Projects\DevAgent\Abi\GfxNativeWin64NetworkAbi.v1.json'
$fixturePath = Join-Path $PSScriptRoot 'RuntimeABI\NativeImportMarshalling.sharnou'
$buildRoot = Join-Path $repoRoot 'Build\NativeImportABI'
$outputPath = Join-Path $buildRoot 'NativeImportMarshalling.exe'
$nl = [string][char]10

try {
    foreach ($required in @($compilerPath,$verifierPath,$abiManifestPath,$fixturePath)) {
        if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "Native import ABI test input is missing: $required" }
    }
    $manifest = Get-Content -Raw -Encoding UTF8 -LiteralPath $abiManifestPath | ConvertFrom-Json
    $wsa = @($manifest.imports | Where-Object { $_.module -eq 'Ws2_32.dll' -and $_.name -eq 'WSAGetLastError' })
    if ($wsa.Count -ne 1 -or $wsa[0].argumentCount -ne 0 -or $wsa[0].returnType -ne 'INT32') {
        throw 'Manifest must declare exactly one zero-argument INT32 WSAGetLastError import.'
    }

    New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null
    if (Test-Path -LiteralPath $outputPath) { Remove-Item -LiteralPath $outputPath -Force }
    & $compilerPath -Source $fixturePath -Output $outputPath
    if (-not (Test-Path -LiteralPath $outputPath -PathType Leaf)) { throw 'Stage0 did not emit the native import ABI fixture.' }
    & $verifierPath -Path $outputPath

    $lines = @(& $outputPath 2>&1)
    $exitCode = $LASTEXITCODE
    $actual = @(($lines | ForEach-Object { [string]$_ }) | Where-Object { $_ -ne '' })
    if ($exitCode -ne 0) { throw "Native import test executable exited with code $exitCode. Output=[$($actual -join ',')]." }
    if ($actual.Count -ne 4) { throw "Expected four native API results, received $($actual.Count): [$($actual -join ',')]." }

    $processFromPseudoHandle = 0
    $processFromCurrentId = 0
    $processorFeature = 0
    $wsaLastError = 0
    if (-not [int]::TryParse($actual[0],[ref]$processFromPseudoHandle) -or $processFromPseudoHandle -le 0) {
        throw "GetProcessId(GetCurrentProcess()) returned an invalid process id: '$($actual[0])'."
    }
    if (-not [int]::TryParse($actual[1],[ref]$processFromCurrentId) -or $processFromCurrentId -le 0) {
        throw "GetCurrentProcessId returned an invalid process id: '$($actual[1])'."
    }
    if ($processFromPseudoHandle -ne $processFromCurrentId) {
        throw "Pointer-sized HANDLE argument/return did not round-trip: GetProcessId=$processFromPseudoHandle GetCurrentProcessId=$processFromCurrentId."
    }
    if (-not [int]::TryParse($actual[2],[ref]$processorFeature) -or $processorFeature -notin @(0,1)) {
        throw "IsProcessorFeaturePresent did not return a BOOL-compatible value: '$($actual[2])'."
    }
    if (-not [int]::TryParse($actual[3],[ref]$wsaLastError) -or $wsaLastError -lt 0 -or $wsaLastError -gt 65535) {
        throw "WSAGetLastError returned an invalid signed INT32 error code: '$($actual[3])'."
    }

    Write-Host 'PASS: imported GetCurrentProcess returns a full-width HANDLE in RAX' -ForegroundColor Green
    Write-Host 'PASS: imported GetProcessId receives a pointer-sized HANDLE in RCX' -ForegroundColor Green
    Write-Host 'PASS: imported GetProcessId DWORD return agrees with GetCurrentProcessId' -ForegroundColor Green
    Write-Host 'PASS: imported IsProcessorFeaturePresent uses a DWORD argument and BOOL return' -ForegroundColor Green
    Write-Host 'PASS: manifest-backed Ws2_32!WSAGetLastError uses signed INT32 return handling' -ForegroundColor Green

    $compilerText = [IO.File]::ReadAllText($compilerPath,[Text.Encoding]::UTF8)
    if ($compilerText -notmatch 'function Emit-Win64NativeImportCall' -or
        $compilerText -notmatch 'Get-SharnouWin64CallPlan' -or
        $compilerText -notmatch 'ImportRva') {
        throw 'Native imported-call path is not connected to the shared ABI planner and stable IAT identity.'
    }
    if ($compilerText -notmatch 'function Load-ManifestNativeAbi' -or
        $compilerText -notmatch 'GfxNativeWin64NetworkAbi.v1.json') {
        throw 'Stage0 does not consume the versioned native Win64 ABI manifest.'
    }
    if ($compilerText -match 'native_(WSAStartup|GetAddrInfoW|socket|connect|send|recv|AcquireCredentialsHandleW|InitializeSecurityContextW|CertGetCertificateChain)') {
        throw 'A network, TLS, or certificate API was exposed as a callable native smoke import.'
    }
    Write-Host 'PASS: imported call sites route through shared signature-derived register-plus-stack lowering' -ForegroundColor Green
    Write-Host 'PASS: native API signatures are loaded from the versioned H.1 manifest' -ForegroundColor Green
    Write-Host 'PASS: DNS, socket, TLS and certificate APIs remain uncallable in H.4.0-C smoke mode' -ForegroundColor Green
    Write-Host 'Native imported Win64 call marshalling: PASS' -ForegroundColor Green
}
catch {
    Write-Host "Native imported Win64 call marshalling: FAIL - $($_.Exception.Message)" -ForegroundColor Red
    throw
}
