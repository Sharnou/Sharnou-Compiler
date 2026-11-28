Set-StrictMode -Version 2.0
Import-Module (Join-Path $PSScriptRoot 'GfxTokenizerArtifactQualification.psm1') -Force

$script:GfxHubRepository='HuggingFaceTB/SmolLM2-135M-Instruct'
$script:GfxHubRevision='02e84e7cc564d9c3ca090f978a4da4698ccaac29'
$script:GfxHubFiles=@('tokenizer.json','tokenizer_config.json','vocab.json','merges.txt','special_tokens_map.json')
$script:GfxHubMaxBytes=@{'tokenizer.json'=8388608;'tokenizer_config.json'=262144;'vocab.json'=8388608;'merges.txt'=4194304;'special_tokens_map.json'=65536}

function Get-GfxOptionalProperty {
 param($Object,[string[]]$Names)
 if($null -eq $Object){return $null}
 foreach($name in $Names){
  if($Object -is [System.Collections.IDictionary]){
   if($Object.Contains($name)){return $Object[$name]}
  } else {
   $property=$Object.PSObject.Properties[$name]
   if($null -ne $property){return $property.Value}
  }
 }
 return $null
}

function Get-GfxGitBlobSha1 {
 [CmdletBinding()]
 param([Parameter(Mandatory=$true)][byte[]]$Bytes)
 $header=[Text.Encoding]::ASCII.GetBytes(('blob {0}' -f $Bytes.Length))
 $payload=New-Object byte[] ($header.Length+1+$Bytes.Length)
 [Buffer]::BlockCopy($header,0,$payload,0,$header.Length)
 $payload[$header.Length]=0
 if($Bytes.Length -gt 0){[Buffer]::BlockCopy($Bytes,0,$payload,$header.Length+1,$Bytes.Length)}
 $algorithm=[Security.Cryptography.SHA1]::Create()
 try {
  $hash=$algorithm.ComputeHash($payload)
  return ([BitConverter]::ToString($hash).Replace('-','').ToLowerInvariant())
 } finally {$algorithm.Dispose()}
}

function Get-GfxByteArraySha256 {
 param([byte[]]$Bytes)
 $algorithm=[Security.Cryptography.SHA256]::Create()
 try{return ([BitConverter]::ToString($algorithm.ComputeHash($Bytes)).Replace('-','').ToLowerInvariant())}
 finally{$algorithm.Dispose()}
}

function Get-GfxHfRevisionMetadata {
 [CmdletBinding()]
 param([string]$ExpectedRevision=$script:GfxHubRevision)
 if($ExpectedRevision -cne $script:GfxHubRevision){throw 'Only the pinned immutable Hugging Face revision is accepted.'}
 $uri=New-Object Uri(("https://huggingface.co/api/models/$($script:GfxHubRepository)/revision/$ExpectedRevision" + '?blobs=true'))
 if($uri.Scheme -cne 'https' -or $uri.Host -cne 'huggingface.co' -or $uri.AbsolutePath -notlike '/api/models/*/revision/*'){throw 'Hugging Face metadata endpoint failed origin validation.'}
 $request=[System.Net.HttpWebRequest]::Create($uri)
 $request.Method='GET'
 $request.AllowAutoRedirect=$false
 $request.Timeout=20000
 $request.ReadWriteTimeout=20000
 $request.UserAgent='SharnouDevAgent-DGA-GFX-0.5F'
 $request.Accept='application/json'
 [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
 $response=$null
 try {
  $response=$request.GetResponse()
  if([int]$response.StatusCode -ne 200){throw ('Hugging Face metadata returned HTTP status {0}.' -f [int]$response.StatusCode)}
  if($response.ResponseUri.Host -cne 'huggingface.co' -or $response.ResponseUri.Scheme -cne 'https'){throw 'Hugging Face metadata response origin changed.'}
  if($response.ContentLength -gt 1048576){throw 'Hugging Face metadata response exceeds the 1 MiB cap.'}
  $stream=$response.GetResponseStream()
  $memory=New-Object IO.MemoryStream
  $buffer=New-Object byte[] 8192
  try {
   while(($read=$stream.Read($buffer,0,$buffer.Length)) -gt 0){
    if(($memory.Length+$read) -gt 1048576){throw 'Hugging Face metadata response exceeds the 1 MiB cap.'}
    $memory.Write($buffer,0,$read)
   }
   $encoding=New-Object Text.UTF8Encoding($false,$true)
   $json=$encoding.GetString($memory.ToArray())
  } finally {$memory.Dispose();$stream.Dispose()}
 } catch [System.Net.WebException] {
  $status='NETWORK_OR_HTTP_FAILURE'
  if($null -ne $_.Exception.Response){
   try{$status=('HTTP_{0}' -f [int]$_.Exception.Response.StatusCode)}catch{}
   $_.Exception.Response.Close()
  }
  throw ('Hugging Face metadata request failed: {0}.' -f $status)
 } finally {if($null -ne $response){$response.Close()}}
 try{$document=ConvertFrom-Json -InputObject $json -ErrorAction Stop}catch{throw 'Hugging Face metadata response is not valid JSON.'}
 $commit=Get-GfxOptionalProperty $document @('sha','commit_id')
 if([string]$commit -cne $ExpectedRevision){throw 'Hugging Face metadata did not resolve to the exact pinned commit.'}
 if($null -eq (Get-GfxOptionalProperty $document @('siblings'))){throw 'Hugging Face metadata omitted the repository file inventory.'}
 return $document
}

function Test-GfxHubTokenizerArtifactProvenance {
 [CmdletBinding()]
 param(
  [Parameter(Mandatory=$true)][string]$ArtifactRoot,
  [Parameter(Mandatory=$true)]$HubMetadata,
  [string]$ExpectedRevision=$script:GfxHubRevision
 )
 if($ExpectedRevision -cne $script:GfxHubRevision){throw 'Only the pinned immutable Hugging Face revision is accepted.'}
 $root=[IO.Path]::GetFullPath($ArtifactRoot)
 if(-not(Test-Path -LiteralPath $root -PathType Container)){throw 'ArtifactRoot must be an existing directory.'}
 $rootItem=Get-Item -LiteralPath $root -Force
 if(($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint)-ne 0){throw 'ArtifactRoot cannot be a reparse point.'}
 $commit=Get-GfxOptionalProperty $HubMetadata @('sha','commit_id')
 if([string]$commit -cne $ExpectedRevision){throw 'Hub metadata commit does not match the pinned immutable revision.'}
 $siblings=Get-GfxOptionalProperty $HubMetadata @('siblings')
 if($null -eq $siblings){throw 'Hub metadata is missing its siblings list.'}
 $observed=New-Object 'System.Collections.Generic.List[object]'
 foreach($name in $script:GfxHubFiles){
  $matches=@()
  foreach($entry in @($siblings)){
   $path=Get-GfxOptionalProperty $entry @('rfilename','path')
   if([string]$path -ceq $name){$matches+=,$entry}
  }
  if($matches.Count -ne 1){throw "Hub metadata must contain exactly one entry for '$name'."}
  $meta=$matches[0]
  $expectedSize=Get-GfxOptionalProperty $meta @('size')
  if($null -eq $expectedSize -or ($expectedSize -isnot [int] -and $expectedSize -isnot [long]) -or [long]$expectedSize -lt 1 -or [long]$expectedSize -gt [long]$script:GfxHubMaxBytes[$name]){throw "Hub metadata byte count for '$name' is missing or outside the qualified file bound."}
  $full=[IO.Path]::GetFullPath((Join-Path $root $name))
  $prefix=$root.TrimEnd([IO.Path]::DirectorySeparatorChar,[IO.Path]::AltDirectorySeparatorChar)+[IO.Path]::DirectorySeparatorChar
  if(-not $full.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)){throw 'Artifact path escapes the intake root.'}
  if(-not(Test-Path -LiteralPath $full -PathType Leaf)){throw "Required staged artifact '$name' is missing."}
  $item=Get-Item -LiteralPath $full -Force
  if(($item.Attributes -band [IO.FileAttributes]::ReparsePoint)-ne 0){throw "Reparse-point artifact '$name' is rejected."}
  if([long]$item.Length -ne [long]$expectedSize){throw "Local byte count does not match the upstream size for '$name'."}
  $bytes=[IO.File]::ReadAllBytes($full)
  $localSha256=Get-GfxByteArraySha256 -Bytes $bytes
  $lfs=Get-GfxOptionalProperty $meta @('lfs')
  $lfsOid=Get-GfxOptionalProperty $lfs @('oid','sha256','file_oid')
  $blobId=Get-GfxOptionalProperty $meta @('blobId','blob_id')
  $evidence=$null
  $upstreamSha256=$null
  $localGitBlobSha1=$null
  if($null -ne $lfsOid -and -not [string]::IsNullOrWhiteSpace([string]$lfsOid)){
   $digest=([string]$lfsOid -replace '^sha256:','').ToLowerInvariant()
   if($digest -notmatch '^[0-9a-f]{64}$'){throw "Upstream LFS digest for '$name' is malformed."}
   if($digest -cne $localSha256){throw "Local SHA-256 does not match upstream LFS digest for '$name'."}
   $lfsSize=Get-GfxOptionalProperty $lfs @('size')
   if($null -ne $lfsSize -and [long]$lfsSize -ne [long]$item.Length){throw "Upstream LFS size disagrees for '$name'."}
   $evidence='HUGGINGFACE_LFS_SHA256_MATCH'
   $upstreamSha256=$digest
  } else {
   if($null -eq $blobId -or [string]$blobId -notmatch '^[0-9a-fA-F]{40}$'){throw "Hub metadata has no supported Git blob ID or LFS SHA-256 for '$name'."}
   $localGitBlobSha1=Get-GfxGitBlobSha1 -Bytes $bytes
   if($localGitBlobSha1 -cne ([string]$blobId).ToLowerInvariant()){throw "Local Git blob SHA-1 does not match the pinned upstream object for '$name'."}
   $evidence='HUGGINGFACE_GIT_BLOB_SHA1_MATCH'
  }
  $observed.Add([pscustomobject]@{
   path=$name
   byteCount=[long]$item.Length
   localSha256=$localSha256
   localGitBlobSha1=$localGitBlobSha1
   upstreamBlobId=[string]$blobId
   upstreamLfsSha256=$upstreamSha256
   upstreamByteCount=[long]$expectedSize
   sourceRevision=$ExpectedRevision
   sourceRevisionVerified=$true
   upstreamDigestEvidence=$evidence
   provenanceState='MATCHED_PINNED_UPSTREAM_OBJECT'
  })
 }
 return [pscustomobject]@{
  repository=$script:GfxHubRepository
  revision=$ExpectedRevision
  revisionVerified=$true
  verifiedArtifactCount=$observed.Count
  artifacts=$observed.ToArray()
  verificationMethod='PINNED_HUB_COMMIT_PLUS_GIT_BLOB_ID_OR_LFS_SHA256_AND_EXACT_BYTE_COUNT'
 }
}

function Measure-GfxTokenizerArtifactProvenance {
 [CmdletBinding()]
 param(
  [Parameter(Mandatory=$true)][string]$ArtifactRoot,
  [Parameter(Mandatory=$true)][string]$OutputPath,
  [switch]$EnableNetwork,
  [switch]$ForceOutput
 )
 if(-not $EnableNetwork){throw 'Online provenance retrieval requires explicit EnableNetwork opt-in.'}
 $root=[IO.Path]::GetFullPath($ArtifactRoot)
 $output=[IO.Path]::GetFullPath($OutputPath)
 $parent=Split-Path -Parent $output
 if(-not(Test-Path -LiteralPath $parent -PathType Container)){throw 'Receipt output directory must already exist.'}
 $rootPrefix=$root.TrimEnd([IO.Path]::DirectorySeparatorChar,[IO.Path]::AltDirectorySeparatorChar)+[IO.Path]::DirectorySeparatorChar
 if($output.StartsWith($rootPrefix,[StringComparison]::OrdinalIgnoreCase)){throw 'Provenance receipt must be written outside the artifact intake directory.'}
 if((Test-Path -LiteralPath $output) -and -not $ForceOutput){throw 'Receipt output already exists; use ForceOutput to replace it.'}
 $temporary=Join-Path $parent ('.gfx-tokenizer-local-'+[guid]::NewGuid().ToString('N')+'.json')
 try {
  Measure-GfxTokenizerArtifactBundle -ArtifactRoot $root -OutputPath $temporary | Out-Null
  $base=Get-Content -Raw -LiteralPath $temporary | ConvertFrom-Json
  $metadata=Get-GfxHfRevisionMetadata
  $proof=Test-GfxHubTokenizerArtifactProvenance -ArtifactRoot $root -HubMetadata $metadata
  foreach($item in $proof.artifacts){
   $record=$base.artifactEvidence.PSObject.Properties[$item.path].Value
   $record.sourceRevisionVerified=$true
   $record.upstreamSha256=$item.upstreamLfsSha256
   $record.upstreamBlobId=$item.upstreamBlobId
   $record.localGitBlobSha1=$item.localGitBlobSha1
   $record.upstreamByteCount=$item.upstreamByteCount
   $record.upstreamDigestEvidence=$item.upstreamDigestEvidence
   $record.qualificationState='UPSTREAM_OBJECT_MATCHED_REVIEW_PENDING'
  }
  $base.intakeMode='ONLINE_PINNED_HUB_METADATA_PLUS_OPERATOR_STAGED_BYTES'
  $base.provenance=[ordered]@{
   repository=$proof.repository
   immutableRevision=$proof.revision
   revisionVerified=$proof.revisionVerified
   verifiedArtifactCount=$proof.verifiedArtifactCount
   verificationMethod=$proof.verificationMethod
   metadataEndpoint='https://huggingface.co/api/models/HuggingFaceTB/SmolLM2-135M-Instruct/revision/02e84e7cc564d9c3ca090f978a4da4698ccaac29?blobs=true'
   retrievedUtc=[DateTime]::UtcNow.ToString('o')
   reviewerStatus='PENDING_INDEPENDENT_SECOND_REVIEW'
  }
  $base.qualificationState='UPSTREAM_REVISION_AND_ARTIFACT_OBJECTS_MATCHED_SECOND_REVIEW_PENDING'
  $base.approval=[ordered]@{
   independentReviewRequired=$true
   secondReviewerRequired=$true
   artifactLockMayBeUpdated=$false
   inferenceMayBeEnabled=$false
   goldenVectorQualificationRequired=$true
  }
  $json=ConvertTo-Json -InputObject $base -Depth 20
  [IO.File]::WriteAllText($output,$json,(New-Object Text.UTF8Encoding($false)))
  return [pscustomobject]@{
   receiptPath=$output
   qualificationState=$base.qualificationState
   verifiedArtifactCount=$proof.verifiedArtifactCount
   immutableRevision=$proof.revision
   artifactLockMayBeUpdated=$false
   inferenceMayBeEnabled=$false
  }
 } finally {
  if(Test-Path -LiteralPath $temporary){Remove-Item -LiteralPath $temporary -Force}
 }
}

Export-ModuleMember -Function Get-GfxGitBlobSha1,Get-GfxHfRevisionMetadata,Test-GfxHubTokenizerArtifactProvenance,Measure-GfxTokenizerArtifactProvenance
