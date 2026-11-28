[CmdletBinding()]param()
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2.0
$root=Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'Tools\DevAgent\GfxHubArtifactProvenance.psm1') -Force
$script:Passed=0;$script:Failed=0
function Assert-HubProof {param([bool]$Ok,[string]$Name)if($Ok){$script:Passed++;Write-Host "PASS: $Name"}else{$script:Failed++;Write-Host "FAIL: $Name"}}
function Reject-HubProof {param([scriptblock]$Action,[string]$Name)$bad=$false;try{& $Action}catch{$bad=$true};Assert-HubProof $bad $Name}

$temp=Join-Path ([IO.Path]::GetTempPath()) ('sharnou-hub-proof-'+[guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($temp)|Out-Null
$revision='02e84e7cc564d9c3ca090f978a4da4698ccaac29'
$names=@('tokenizer.json','tokenizer_config.json','vocab.json','merges.txt','special_tokens_map.json')
$entries=New-Object 'System.Collections.Generic.List[object]'
$utf8=New-Object Text.UTF8Encoding($false)
try {
 foreach($name in $names){
  $content="fixture:$name"+[Environment]::NewLine
  $path=Join-Path $temp $name
  [IO.File]::WriteAllText($path,$content,$utf8)
  $bytes=[IO.File]::ReadAllBytes($path)
  $entries.Add([pscustomobject]@{rfilename=$name;size=[long]$bytes.Length;blobId=(Get-GfxGitBlobSha1 -Bytes $bytes)})
 }
 $metadata=[pscustomobject]@{sha=$revision;siblings=$entries.ToArray()}
 $proof=Test-GfxHubTokenizerArtifactProvenance -ArtifactRoot $temp -HubMetadata $metadata
 $knownHash=Get-GfxGitBlobSha1 -Bytes ([Text.Encoding]::ASCII.GetBytes(('hello'+[char]10)) )
 Assert-HubProof ($knownHash -ceq 'ce013625030ba8dba906f756967f9e9ca394464a') 'Git blob SHA-1 implementation matches the canonical known-object vector'
 Assert-HubProof ($proof.revisionVerified -and $proof.verifiedArtifactCount -eq 5) 'all five staged files match metadata for the exact immutable Hub commit'
 Assert-HubProof (@($proof.artifacts|Where-Object{$_.upstreamDigestEvidence -eq 'HUGGINGFACE_GIT_BLOB_SHA1_MATCH'}).Count -eq 5) 'Git blob object identifiers are independently recomputed from local file bytes'
 Assert-HubProof (@($proof.artifacts|Where-Object{$_.localSha256 -match '^[0-9a-f]{64}$'}).Count -eq 5) 'SHA-256 and exact size are recorded after source-object verification'

 $lfsPath=Join-Path $temp 'tokenizer.json'
 $lfsBytes=[IO.File]::ReadAllBytes($lfsPath)
 $shaObject=[Security.Cryptography.SHA256]::Create()
 try{$lfsSha=([BitConverter]::ToString($shaObject.ComputeHash($lfsBytes))).Replace('-','').ToLowerInvariant()}finally{$shaObject.Dispose()}
 $lfsMetadata=[pscustomobject]@{
  sha=$revision
  siblings=@(
   [pscustomobject]@{rfilename='tokenizer.json';size=[long]$lfsBytes.Length;lfs=[pscustomobject]@{oid="sha256:$lfsSha";size=[long]$lfsBytes.Length}}
   $entries[1];$entries[2];$entries[3];$entries[4]
  )
 }
 $lfsProof=Test-GfxHubTokenizerArtifactProvenance -ArtifactRoot $temp -HubMetadata $lfsMetadata
 Assert-HubProof ($lfsProof.artifacts[0].upstreamLfsSha256 -ceq $lfsSha -and $lfsProof.artifacts[0].upstreamDigestEvidence -eq 'HUGGINGFACE_LFS_SHA256_MATCH') 'Git LFS SHA-256 evidence is checked against the exact local bytes'

 Reject-HubProof { Test-GfxHubTokenizerArtifactProvenance -ArtifactRoot $temp -HubMetadata ([pscustomobject]@{sha='main';siblings=$entries.ToArray()}) } 'mutable branch aliases are rejected as provenance evidence'
 $wrongSize=@($entries.ToArray())
 $wrongSize[0]=[pscustomobject]@{rfilename=$names[0];size=999;blobId=$entries[0].blobId}
 Reject-HubProof { Test-GfxHubTokenizerArtifactProvenance -ArtifactRoot $temp -HubMetadata ([pscustomobject]@{sha=$revision;siblings=$wrongSize}) } 'upstream byte-count mismatch is rejected'
 $wrongBlob=@($entries.ToArray())
 $wrongBlob[0]=[pscustomobject]@{rfilename=$names[0];size=$entries[0].size;blobId=('0'*40)}
 Reject-HubProof { Test-GfxHubTokenizerArtifactProvenance -ArtifactRoot $temp -HubMetadata ([pscustomobject]@{sha=$revision;siblings=$wrongBlob}) } 'wrong Git blob identifier is rejected'
 $missing=@($entries.ToArray()|Where-Object{$_.rfilename -ne 'merges.txt'})
 Reject-HubProof { Test-GfxHubTokenizerArtifactProvenance -ArtifactRoot $temp -HubMetadata ([pscustomobject]@{sha=$revision;siblings=$missing}) } 'missing upstream artifact metadata is rejected'
 $badLfs=@($lfsMetadata.siblings)
 $badLfs[0]=[pscustomobject]@{rfilename='tokenizer.json';size=$lfsBytes.Length;lfs=[pscustomobject]@{oid=('sha256:'+'0'*64);size=$lfsBytes.Length}}
 Reject-HubProof { Test-GfxHubTokenizerArtifactProvenance -ArtifactRoot $temp -HubMetadata ([pscustomobject]@{sha=$revision;siblings=$badLfs}) } 'incorrect upstream LFS SHA-256 is rejected'
 [IO.File]::WriteAllText($lfsPath,'tampered bytes',$utf8)
 Reject-HubProof { Test-GfxHubTokenizerArtifactProvenance -ArtifactRoot $temp -HubMetadata $metadata } 'post-staging file tampering is detected'
 Reject-HubProof { Test-GfxHubTokenizerArtifactProvenance -ArtifactRoot $temp -HubMetadata $metadata -ExpectedRevision 'main' } 'profile cannot be redirected to another revision'
} finally {Remove-Item -LiteralPath $temp -Recurse -Force}
Write-Host ''
Write-Host ("DGA-GFX-0.5F Hub provenance tests: {0} passed; {1} failed; {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
if($script:Failed -ne 0){exit 1}
exit 0
