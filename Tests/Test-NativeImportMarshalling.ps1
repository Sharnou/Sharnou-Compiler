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

function Test-ByteSequence {
    param([byte[]] $Haystack, [byte[]] $Needle)
    if ($Needle.Length -eq 0 -or $Needle.Length -gt $Haystack.Length) { return $false }
    for ($i=0; $i -le ($Haystack.Length-$Needle.Length); $i++) {
        $match = $true
        for ($j=0; $j -lt $Needle.Length; $j++) {
            if ($Haystack[$i+$j] -ne $Needle[$j]) { $match=$false; break }
        }
        if ($match) { return $true }
    }
    return $false
}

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
        $compilerText -notmatch 'function Emit-Win64NativeDescriptorCall' -or
        $compilerText -notmatch 'Get-SharnouWin64CallPlan' -or
        $compilerText -notmatch 'Assert-SharnouWin64ArgumentDescriptor' -or
        $compilerText -notmatch 'ImportRva') {
        throw 'Native imported-call path is not connected to the shared ABI planner, typed descriptor validator and stable IAT identity.'
    }
    if ($compilerText -notmatch 'function Load-ManifestNativeAbi' -or
        $compilerText -notmatch 'GfxNativeWin64NetworkAbi.v1.json') {
        throw 'Stage0 does not consume the versioned native Win64 ABI manifest.'
    }
    if ($compilerText -notmatch 'Convert-SharnouWin64ImmediateToBytes') {
        throw 'Stage0 native immediate emission is not connected to the signedness-aware ABI encoder.'
    }
    if ($compilerText -match '\\[BitConverter\\]::GetBytes\\(\\[Int64\\]\\$descriptor\\.Value\\)') {
        throw 'Stage0 still serializes native immediates by narrowing every value through Int64.'
    }
    if ($compilerText -match 'native_(WSAStartup|GetAddrInfoW|socket|connect|send|recv|AcquireCredentialsHandleW|InitializeSecurityContextW|CertGetCertificateChain)') {
        throw 'A network, TLS, or certificate API was exposed as a callable native smoke import.'
    }
    if ($compilerText -match 'function Emit-Win64CallIat') {
        throw 'The legacy stack-only IAT helper remains; imported native calls must use the typed signature planner.'
    }
    $iatCallLines = @($compilerText -split "`r?`n" | Where-Object { $_ -match 'Emit-CallIat\s+-TargetRva' })
    if ($iatCallLines.Count -ne 1 -or $iatCallLines[0] -notmatch 'Signature.ImportRva') {
        throw "IAT call emission is not centralized through the signature-derived planner; found $($iatCallLines.Count) call sites."
    }
    $requiredNativeApis = @(
        'GetStdHandle','WriteFile','ExitProcess','CreateFileA','GetFileSizeEx','ReadFile','CloseHandle',
        'GetModuleHandleA','CreateThread','WaitForSingleObject','CreateMutexA','ReleaseMutex',
        'CreateWindowExA','ShowWindow','UpdateWindow','PeekMessageA','TranslateMessage','DispatchMessageA',
        'DestroyWindow','D3D11CreateDeviceAndSwapChain','CreateDXGIFactory','QueryPerformanceCounter',
        'QueryPerformanceFrequency','IsWindow','GetCurrentProcess','GetProcessId','GetCurrentProcessId',
        'IsProcessorFeaturePresent','WSAGetLastError'
    )
    foreach ($api in $requiredNativeApis) {
        if ($api -eq 'WSAGetLastError') {
            if (@($manifest.imports | Where-Object { $_.module -eq 'Ws2_32.dll' -and $_.name -eq $api -and $_.returnType -eq 'INT32' -and $_.argumentCount -eq 0 }).Count -ne 1) {
                throw "Native import '$api' does not have exactly one manifest-backed signed INT32 no-argument signature."
            }
            continue
        }
        if ($compilerText -notmatch ("Name\s*=\s*'{0}'" -f [regex]::Escape($api))) {
            throw "Native import '$api' has no explicit typed Win64 signature registry entry."
        }
    }
    if ($compilerText -notmatch '\$script:NativeImports\s*=\s*\$script:NativeAbiManifest\.Imports' -or
        $compilerText -notmatch 'foreach\s*\(\$entry\s+in\s+\$manifest\.imports\)') {
        throw 'Manifest import signatures are not converted into the compiler-owned typed native import registry.'
    }
    if ($compilerText -notmatch 'LPTHREAD_START_ROUTINE.*LPVOID.*DWORD.*LPDWORD' -or
        $compilerText -notmatch "LPTHREAD_START_ROUTINE is restricted to the compiler-owned") {
        throw 'The thread-start callback parameter is not constrained to the reviewed compiler-owned callback signature.'
    }
    if (@([regex]::Matches($compilerText,'-ApiIsVariadic\s+\$true')).Count -ne 2) {
        throw 'Each wsprintfA use must declare a concrete, typed, call-site-pinned variadic expansion.'
    }
    Write-Host 'PASS: every imported IAT call routes through the single signature-derived register-plus-stack emitter' -ForegroundColor Green
    Write-Host 'PASS: legacy stack-only import helper and call-site-authored IAT register setup are absent' -ForegroundColor Green
    Write-Host 'PASS: native Win32 imports have explicit DLL/symbol/type descriptors' -ForegroundColor Green
    Write-Host 'PASS: variadic wsprintfA calls pin concrete integer vararg types at each call site' -ForegroundColor Green
    Write-Host 'PASS: thread callback is restricted to the compiler-owned typed worker entry point' -ForegroundColor Green

    $image = [IO.File]::ReadAllBytes($outputPath)
    if (-not (Test-ByteSequence -Haystack $image -Needle ([byte[]]@(0x48,0x63,0xC0)))) {
        throw 'Signed 32-bit return path does not contain the required RAX sign-extension encoding.'
    }
    if (-not (Test-ByteSequence -Haystack $image -Needle ([byte[]]@(0x89,0xC0)))) {
        throw 'Unsigned 32-bit return path does not contain the required RAX zero-extension encoding.'
    }
    Write-Host 'PASS: generated native call machine code includes signed and unsigned 32-bit return extension' -ForegroundColor Green

    # Compile the 12-argument D3D11 path and independently verify the PE, but
    # do not launch the executable: hosted CI is not an interactive GPU desktop.
    $d3dFixturePath = Join-Path $PSScriptRoot 'RuntimeABI\D3D11ImportCompileOnly.sharnou'
    $d3dOutputPath = Join-Path $buildRoot 'D3D11ImportCompileOnly.exe'
    if (-not (Test-Path -LiteralPath $d3dFixturePath -PathType Leaf)) {
        throw 'D3D11 compile-only import fixture is missing.'
    }
    if (Test-Path -LiteralPath $d3dOutputPath) { Remove-Item -LiteralPath $d3dOutputPath -Force }
    & $compilerPath -Source $d3dFixturePath -Output $d3dOutputPath
    if (-not (Test-Path -LiteralPath $d3dOutputPath -PathType Leaf)) {
        throw 'Stage0 did not emit the D3D11 typed-import compile-only PE.'
    }
    & $verifierPath -Path $d3dOutputPath
    $d3dImage = [IO.File]::ReadAllBytes($d3dOutputPath)
    $d3dPe = [int][BitConverter]::ToUInt32($d3dImage,0x3C)
    $d3dSectionCount = [int][BitConverter]::ToUInt16($d3dImage,$d3dPe+6)
    $d3dOptional = $d3dPe + 24
    $d3dSectionTable = $d3dOptional + [int][BitConverter]::ToUInt16($d3dImage,$d3dPe+20)
    $d3dText = $null
    for ($sectionIndex=0; $sectionIndex -lt $d3dSectionCount; $sectionIndex++) {
        $sectionHeader = $d3dSectionTable + ($sectionIndex * 40)
        $sectionName = [Text.Encoding]::ASCII.GetString($d3dImage,$sectionHeader,8).Trim([char[]]@(0))
        if ($sectionName -eq '.text') {
            $rawSize = [int][BitConverter]::ToUInt32($d3dImage,$sectionHeader+16)
            $rawPointer = [int][BitConverter]::ToUInt32($d3dImage,$sectionHeader+20)
            $d3dText = [byte[]]::new($rawSize)
            [Buffer]::BlockCopy($d3dImage,$rawPointer,$d3dText,0,$rawSize)
            break
        }
    }
    if ($null -eq $d3dText) { throw 'D3D11 compile-only PE has no .text section.' }
    $d3dEncodings = [System.Collections.Generic.List[byte[]]]::new()
    $d3dEncodings.Add([byte[]]@(0x48,0x81,0xEC,0x60,0x00,0x00,0x00))
    $d3dEncodings.Add([byte[]]@(0x48,0x89,0x44,0x24,0x58))
    $d3dEncodings.Add([byte[]]@(0x48,0x89,0xC1))
    $d3dEncodings.Add([byte[]]@(0x48,0x89,0xC2))
    $d3dEncodings.Add([byte[]]@(0x49,0x89,0xC0))
    $d3dEncodings.Add([byte[]]@(0x49,0x89,0xC1))
    foreach ($encoding in $d3dEncodings) {
        if (-not (Test-ByteSequence -Haystack $d3dText -Needle $encoding)) {
            throw 'D3D11 12-argument native call is missing an expected shared-planner register/stack encoding.'
        }
    }
    if ($compilerText -notmatch "Name='D3D11CreateDeviceAndSwapChain'; Types=@\('LPVOID','INT32','HMODULE','DWORD','PD3D_FEATURE_LEVEL','UINT','UINT','PDXGI_SWAP_CHAIN_DESC','PPDXGI_SWAP_CHAIN','PPD3D11_DEVICE','PD3D_FEATURE_LEVEL','PPD3D11_DEVICE_CONTEXT'\)") {
        throw 'D3D11CreateDeviceAndSwapChain does not have its exact typed 12-argument signature declaration.'
    }
    Write-Host 'PASS: 12-argument D3D11 import compiled through shared register-plus-stack lowering' -ForegroundColor Green
    Write-Host 'PASS: D3D11 .text contains 96-byte aligned outgoing frame and argument-12 stack slot' -ForegroundColor Green
    Write-Host 'PASS: D3D11 compile-only PE independently verifies; device execution intentionally not claimed' -ForegroundColor Green
    Write-Host 'PASS: DNS, sockets, TLS and certificate APIs remain uncallable in H.4.0-C smoke mode' -ForegroundColor Green
    Write-Host 'Native imported Win64 call marshalling: PASS' -ForegroundColor Green
}
catch {
    Write-Host "Native imported Win64 call marshalling: FAIL - $($_.Exception.Message)" -ForegroundColor Red
    throw
}
