[CmdletBinding()]param()
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2.0
$root=Split-Path -Parent $PSScriptRoot
$manifestPath=Join-Path $root 'Projects\DevAgent\Abi\GfxNativeWin64NetworkAbi.v1.json'
$schemaPath=Join-Path $root 'Schemas\DevAgent\GfxNativeWin64NetworkAbi.v1.schema.json'
$compilerPath=Join-Path $root 'Stage0\SharnouCompiler.ps1'
$manifest=Get-Content -Raw -LiteralPath $manifestPath | ConvertFrom-Json
$schema=Get-Content -Raw -LiteralPath $schemaPath | ConvertFrom-Json
$compiler=[IO.File]::ReadAllText($compilerPath)
$typeNames=@($manifest.types.PSObject.Properties | ForEach-Object { $_.Name })
$typeMetadata=@{}
foreach($typeProperty in $manifest.types.PSObject.Properties){$typeMetadata[$typeProperty.Name]=$typeProperty.Value}
$script:Passed=0;$script:Failed=0
function Assert-H1 {param([bool]$Ok,[string]$Name)if($Ok){$script:Passed++;Write-Host "PASS: $Name"}else{$script:Failed++;Write-Host "FAIL: $Name"}}
Assert-H1 ($manifest.schema -eq 'sharnou.devagent.win64-network-tls-abi.v1' -and $schema.properties.schema.const -eq $manifest.schema) 'versioned ABI manifest matches its schema identifier'
Assert-H1 ($manifest.status -eq 'CONTRACT_ONLY_NATIVE_IMPORTER_NOT_IMPLEMENTED' -and $manifest.abiAcceptanceGates.nativeImporter -eq 'BLOCKED') 'contract status cannot be mistaken for an implemented native import feature'
Assert-H1 ($manifest.target.architecture -eq 'AMD64' -and $manifest.target.format -eq 'PE32+' -and $manifest.target.pointerSize -eq 8 -and $manifest.target.endianness -eq 'LITTLE_ENDIAN') 'target is explicitly pinned to Windows x64 PE32+ and eight-byte pointers'
Assert-H1 (($manifest.callingConvention.integerArgumentRegisters -join ',') -eq 'RCX,RDX,R8,R9' -and $manifest.callingConvention.shadowSpaceBytes -eq 32 -and $manifest.callingConvention.callSiteStackAlignment -eq 16) 'Win64 register, shadow-space and stack-alignment contract is explicit'
Assert-H1 (($manifest.callingConvention.nonvolatileRegisters -contains 'RBX') -and ($manifest.callingConvention.nonvolatileRegisters -contains 'R15') -and ($manifest.callingConvention.nonvolatileRegisters -contains 'XMM15')) 'GPR and XMM nonvolatile preservation is included'
$allowed=@('Ws2_32.dll','Secur32.dll','Crypt32.dll')
Assert-H1 (($manifest.allowedModules.Count -eq 3) -and (@($manifest.allowedModules | Where-Object { $allowed -notcontains $_ }).Count -eq 0)) 'only the three explicit Windows networking/TLS modules are allowed'
$keys=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
$allMethods=$true;$allTypes=$true
foreach($entry in $manifest.imports){
 if(-not $keys.Add(($entry.module+'!'+$entry.name))){$allMethods=$false}
 if($entry.argumentCount -ne $entry.arguments.Count){$allMethods=$false}
 if($allowed -notcontains $entry.module){$allMethods=$false}
 if($typeNames -notcontains $entry.returnType){$allTypes=$false}
 foreach($arg in $entry.arguments){if($typeNames -notcontains $arg.type){$allTypes=$false}}
}
Assert-H1 ($manifest.imports.Count -ge 20 -and $allMethods) 'import allow-list has unique DLL/symbol keys and exact argument counts'
Assert-H1 $allTypes 'every declared parameter and return type resolves to a manifest type'
$required=@('GetAddrInfoW','FreeAddrInfoW','socket','connect','getpeername','closesocket','AcquireCredentialsHandleW','InitializeSecurityContextW','QueryContextAttributesW','EncryptMessage','DecryptMessage','DeleteSecurityContext','FreeCredentialsHandle','CertGetCertificateChain','CertVerifyCertificateChainPolicy','CertFreeCertificateChain')
$names=@($manifest.imports | ForEach-Object { $_.name })
Assert-H1 (@($required | Where-Object { $names -notcontains $_ }).Count -eq 0) 'resolver, socket, Schannel handshake and certificate-policy operations are specified'
$layoutOk=$true;$fieldTypesOk=$true;$nonOverlapping=$true
foreach($property in $manifest.structures.PSObject.Properties){
 $structure=$property.Value;$previousEnd=0
 if($structure.size -le 0 -or $structure.alignment -le 0 -or ($structure.size % $structure.alignment) -ne 0){$layoutOk=$false}
 foreach($field in @($structure.fields | Sort-Object offset)){
  if($field.offset -lt 0 -or ($field.offset+$field.size) -gt $structure.size){$layoutOk=$false}
  if($field.offset -lt $previousEnd){$nonOverlapping=$false}
  $previousEnd=$field.offset+$field.size
  if($typeNames -notcontains $field.type){$fieldTypesOk=$false}
  elseif($typeMetadata[$field.type].size -ne $field.size){$fieldTypesOk=$false}
 }
}
Assert-H1 $layoutOk 'declared structure fields fit within their x64 size and alignment bounds'
Assert-H1 $nonOverlapping 'declared structure fields do not overlap'
Assert-H1 $fieldTypesOk 'every structure field references a declared type with matching byte width'
Assert-H1 ($manifest.structures.ADDRINFOW.size -eq 48 -and $manifest.structures.SEC_HANDLE.size -eq 16 -and $manifest.structures.SEC_BUFFER.size -eq 16 -and $manifest.structures.SCHANNEL_CRED.size -eq 80 -and $manifest.structures.SCH_CREDENTIALS.size -eq 72 -and $manifest.structures.TLS_PARAMETERS.size -eq 40 -and $manifest.structures.SECPKG_CONTEXT_STREAM_SIZES.size -eq 20) 'resolver, modern Schannel credential, TLS parameters and stream sizes are pinned'
Assert-H1 ($manifest.structures.SCHANNEL_CRED.deprecated -eq $true -and $manifest.structures.SCHANNEL_CRED.replacement -eq 'SCH_CREDENTIALS') 'deprecated SCHANNEL_CRED is explicitly separated from modern SCH_CREDENTIALS'
Assert-H1 (($manifest.ownershipRules.Count -ge 5) -and ($manifest.rejectionRules.Count -ge 5)) 'pointer ownership, handles and fail-closed import rules are documented'
Assert-H1 ($compiler -match '\$script:Builtins' -and $compiler -match 'function Emit-CallIat' -and $compiler -match '\$importSets\s*=') 'Stage0 source confirms compiler-owned builtins, fixed IAT emitter and hardcoded import tables'
Assert-H1 ($compiler -notmatch 'function\s+Emit-TypedImportCall' -and $compiler -notmatch 'function\s+Parse-ImportDeclaration') 'Stage0 source does not falsely advertise a generic typed import compiler path'
Assert-H1 ($compiler -match 'WSAGetLastError' -and $compiler -match 'native_GetCurrentProcess' -and $compiler -notmatch 'WSAStartup|GetAddrInfoW|AcquireCredentialsHandleW|InitializeSecurityContextW|CertGetCertificateChain|CertVerifyCertificateChainPolicy') 'Stage0 exposes only bounded process-identity and thread-local error smoke imports; resolver, socket, TLS and certificate calls remain unavailable'
Assert-H1 ($manifest.sourceAudit.compilerGitBlobSha -eq 'ee01ef77b068df5d149934fbf463c43b34c54bf3') 'audit record binds to the exact inspected Stage0 Git blob'
Write-Host ''
Write-Host ("DGA-GFX-0.5H.1 native Win64 ABI contract: {0} passed; {1} failed; {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
if($script:Failed -ne 0){exit 1}
exit 0
