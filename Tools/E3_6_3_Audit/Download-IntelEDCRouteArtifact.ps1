[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$Repository,[Parameter(Mandatory=$true)][long]$RunId,
    [Parameter(Mandatory=$true)][long]$ArtifactId,[Parameter(Mandatory=$true)][string]$ExpectedArtifactName,
    [Parameter(Mandatory=$true)][string]$ExpectedZipSha256,[Parameter(Mandatory=$true)][long]$ExpectedZipBytes,
    [Parameter(Mandatory=$true)][string]$OutputPath,[Parameter(Mandatory=$true)][string]$Token
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
if($ExpectedZipSha256 -cnotmatch '^[0-9a-f]{64}$'){throw 'Expected ZIP digest is malformed.'}
if([string]::IsNullOrWhiteSpace($Token)){throw 'A workflow-scoped GitHub token is required.'}
if($Repository -cnotmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'){throw 'Repository selector is malformed.'}
[Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.Net.Http
$headers=@{Authorization=('Bearer '+$Token);Accept='application/vnd.github+json';'X-GitHub-Api-Version'='2022-11-28'}
$metadata=Invoke-RestMethod -Method Get -Uri ('https://api.github.com/repos/'+$Repository+'/actions/artifacts/'+$ArtifactId) -Headers $headers -ErrorAction Stop
if([long]$metadata.id -ne $ArtifactId -or [string]$metadata.name -cne $ExpectedArtifactName){throw 'GitHub artifact identity mismatch.'}
if([bool]$metadata.expired){throw 'Pinned artifact has expired.'}
if([long]$metadata.size_in_bytes -ne $ExpectedZipBytes -or [string]$metadata.digest -cne ('sha256:'+$ExpectedZipSha256)){throw 'GitHub artifact metadata size/digest mismatch.'}
if($null -eq $metadata.workflow_run -or [long]$metadata.workflow_run.id -ne $RunId){throw 'Artifact is not from the pinned workflow run.'}

$handler=[System.Net.Http.HttpClientHandler]::new()
$handler.AllowAutoRedirect=$false;$handler.UseCookies=$false;$handler.UseDefaultCredentials=$false;$handler.PreAuthenticate=$false
$client=[System.Net.Http.HttpClient]::new($handler)
$zipBytes=$null;$currentUrl='https://api.github.com/repos/'+$Repository+'/actions/artifacts/'+$ArtifactId+'/zip'
try{
    for($hop=0;$hop -le 5;$hop++){
        $uri=$null
        if(-not [Uri]::TryCreate($currentUrl,[UriKind]::Absolute,[ref]$uri) -or $uri.Scheme -ne 'https'){throw 'Artifact redirect must use absolute HTTPS.'}
        $request=[System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get,$uri)
        $request.Headers.UserAgent.ParseAdd('Sharnou-Intel-EDC-Artifact-Audit/1.0')
        if($uri.Host -eq 'api.github.com' -and $hop -eq 0){
            $request.Headers.Authorization=[System.Net.Http.Headers.AuthenticationHeaderValue]::new('Bearer',$Token)
            $request.Headers.Accept.ParseAdd('application/vnd.github+json')
        }elseif($uri.Host -eq 'api.github.com'){throw 'Refusing to replay API credentials after redirect.'}
        $response=$null
        try{
            $response=$client.SendAsync($request,[System.Net.Http.HttpCompletionOption]::ResponseContentRead).GetAwaiter().GetResult()
            $status=[int]$response.StatusCode
            if($status -ge 200 -and $status -lt 300){$zipBytes=$response.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult();break}
            if($status -in @(301,302,303,307,308)){
                $location=$response.Headers.Location
                if($null -eq $location -or $hop -eq 5){throw 'Artifact redirect missing or exceeds hop limit.'}
                $currentUrl=([Uri]::new($uri,$location)).AbsoluteUri
                continue
            }
            throw ('Artifact ZIP request returned HTTP '+$status+'.')
        }finally{if($null -ne $response){$response.Dispose()};$request.Dispose()}
    }
}finally{$client.Dispose();$handler.Dispose()}
if($null -eq $zipBytes -or $zipBytes.LongLength -ne $ExpectedZipBytes){throw 'Downloaded artifact ZIP is missing or has the wrong byte length.'}
$sha=[Security.Cryptography.SHA256]::Create()
try{$actual=([BitConverter]::ToString($sha.ComputeHash($zipBytes))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
if($actual -cne $ExpectedZipSha256){throw 'Downloaded artifact ZIP SHA-256 mismatch.'}
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$dir=Split-Path -Parent $OutputPath
if(-not [string]::IsNullOrWhiteSpace($dir) -and -not (Test-Path -LiteralPath $dir)){New-Item -ItemType Directory -Path $dir -Force|Out-Null}
$zipPath=$OutputPath+'.zip'
[IO.File]::WriteAllBytes($zipPath,$zipBytes)
$archive=[IO.Compression.ZipFile]::OpenRead($zipPath)
try{
    $entries=@($archive.Entries)
    if($entries.Count -ne 1 -or $entries[0].FullName -cne 'intel-edc-public-route-resolution.json'){throw 'Artifact must contain exactly the expected JSON file; unexpected archive paths are rejected.'}
    if([long]$entries[0].Length -gt 2097152){throw 'Route manifest exceeds 2 MiB.'}
    $stream=$entries[0].Open()
    try{$reader=[IO.StreamReader]::new($stream,[Text.Encoding]::UTF8,$true);try{$json=$reader.ReadToEnd()}finally{$reader.Dispose()}}finally{$stream.Dispose()}
}finally{$archive.Dispose()}
if([string]::IsNullOrWhiteSpace($json)){throw 'Artifact JSON is empty.'}
try{$null=$json|ConvertFrom-Json -ErrorAction Stop}catch{throw 'Artifact entry is not valid JSON.'}
[IO.File]::WriteAllText($OutputPath,$json,(New-Object System.Text.UTF8Encoding($false)))
Remove-Item -LiteralPath $zipPath -Force
Write-Host ('PASS: artifact '+$ArtifactId+'; '+$ExpectedZipBytes+' bytes; SHA-256 '+$actual+'.')
Write-Host 'PASS: exact single-entry archive path verified; artifact bytes were not extracted through an untrusted path.'