[CmdletBinding()]param()
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2.0
$root=Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'Tools\DevAgent\GfxOwnedWebSearch.psm1') -Force
$module=Get-Module GfxOwnedWebSearch
$moduleSource=$module.Definition
$script:Passed=0;$script:Failed=0
function Assert-H2 {param([bool]$Ok,[string]$Name)if($Ok){$script:Passed++;Write-Host "PASS: $Name"}else{$script:Failed++;Write-Host "FAIL: $Name"}}
function Reject-H2 {param([scriptblock]$Action,[string]$Name)$bad=$false;try{& $Action}catch{$bad=$true};Assert-H2 $bad $Name}
function Read-HttpFixture {param([string]$Raw,[int]$Cap=1024)$bytes=[Text.Encoding]::ASCII.GetBytes($Raw);$stream=New-Object IO.MemoryStream;$stream.Write($bytes,0,$bytes.Length);$stream.Position=0;try{return (Read-GfxOwnedHttpResponse -Stream $stream -MaxBytes $Cap -TimeoutMs 1000)}finally{$stream.Dispose()}}
$crlf=([string][char]13)+[char]10
$lf=[string][char]10

Assert-H2 (Test-GfxOwnedPublicAddress -Address ([Net.IPAddress]::Parse('8.8.8.8'))) 'public IPv4 resolver address is accepted'
Assert-H2 (Test-GfxOwnedPublicAddress -Address ([Net.IPAddress]::Parse('2606:4700:4700::1111'))) 'global-unicast IPv6 resolver address is accepted'
$badV4=@('0.1.2.3','10.0.0.1','100.64.0.1','127.0.0.1','169.254.1.1','172.16.0.1','192.0.0.1','192.0.2.1','192.31.196.1','192.52.193.1','192.88.99.1','192.168.1.1','192.175.48.1','198.18.0.1','198.51.100.1','203.0.113.1','224.0.0.1','240.0.0.1','255.255.255.255')
$allBadV4=$true
foreach($ip in $badV4){if(Test-GfxOwnedPublicAddress -Address ([Net.IPAddress]::Parse($ip))){$allBadV4=$false}}
Assert-H2 $allBadV4 'IPv4 private, shared, loopback, link-local, documentation, benchmarking, multicast and reserved ranges are denied'
$badV6=@('::','::1','fc00::1','fe80::1','fec0::1','ff02::1','2001:db8::1','2002::1','2620:4f:8000::1','3fff::1','5f00::1','64:ff9b::808:808','2001::1')
$allBadV6=$true
foreach($ip in $badV6){if(Test-GfxOwnedPublicAddress -Address ([Net.IPAddress]::Parse($ip))){$allBadV6=$false}}
Assert-H2 $allBadV6 'IPv6 non-global, documentation, transition, NAT64 and protocol-assignment ranges are denied'
Assert-H2 (-not(Test-GfxOwnedPublicAddress -Address ([Net.IPAddress]::Parse('::ffff:127.0.0.1')))) 'IPv4-mapped IPv6 addresses are canonicalized and checked as IPv4'
Reject-H2 { Assert-GfxOwnedPublicAddressSet -Addresses @([Net.IPAddress]::Parse('8.8.8.8'),[Net.IPAddress]::Parse('10.0.0.1')) } 'a mixed public/private A/AAAA answer set rejects the entire hostname'
$dedup=@(Assert-GfxOwnedPublicAddressSet -Addresses @([Net.IPAddress]::Parse('8.8.8.8'),[Net.IPAddress]::Parse('8.8.8.8')))
Assert-H2 ($dedup.Count -eq 1) 'validated resolver answers are deduplicated without a second resolution'
Assert-H2 (Test-GfxOwnedPeerAddress -ExpectedAddress ([Net.IPAddress]::Parse('8.8.8.8')) -ActualAddress ([Net.IPAddress]::Parse('8.8.8.8')) -ExpectedPort 443 -ActualPort 443) 'actual connected endpoint must match selected IP and port'
Assert-H2 (-not(Test-GfxOwnedPeerAddress -ExpectedAddress ([Net.IPAddress]::Parse('8.8.8.8')) -ActualAddress ([Net.IPAddress]::Parse('1.1.1.1')) -ExpectedPort 443 -ActualPort 443)) 'peer address mismatch is rejected'
Assert-H2 (-not(Test-GfxOwnedPeerAddress -ExpectedAddress ([Net.IPAddress]::Parse('8.8.8.8')) -ActualAddress ([Net.IPAddress]::Parse('8.8.8.8')) -ExpectedPort 443 -ActualPort 8443)) 'peer port mismatch is rejected'

$length=Read-HttpFixture ('HTTP/1.1 200 OK'+$crlf+'Content-Type: text/plain; charset=utf-8'+$crlf+'Content-Length: 5'+$crlf+'ETag: test'+$crlf+$crlf+'Hello')
Assert-H2 ($length.status -eq 200 -and [Text.Encoding]::UTF8.GetString($length.bytes) -eq 'Hello' -and $length.characterSet -eq 'utf-8' -and $length.etag -eq 'test' -and $length.framing -eq 'CONTENT_LENGTH') 'HTTP Content-Length body and bounded metadata parse correctly'
$chunked=Read-HttpFixture ('HTTP/1.1 200 OK'+$crlf+'Transfer-Encoding: chunked'+$crlf+'Content-Type: text/plain'+$crlf+$crlf+'4'+$crlf+'Wiki'+$crlf+'5'+$crlf+'pedia'+$crlf+'0'+$crlf+$crlf)
Assert-H2 ($chunked.status -eq 200 -and [Text.Encoding]::ASCII.GetString($chunked.bytes) -eq 'Wikipedia' -and $chunked.framing -eq 'CHUNKED') 'HTTP chunked body is decoded with strict CRLF framing'
$closed=Read-HttpFixture ('HTTP/1.1 200 OK'+$crlf+'Connection: close'+$crlf+'Content-Type: text/plain'+$crlf+$crlf+'abc')
Assert-H2 ([Text.Encoding]::ASCII.GetString($closed.bytes) -eq 'abc' -and $closed.framing -eq 'CONNECTION_CLOSE') 'HTTP close-delimited body is consumed only until stream EOF'
$redirect=Read-HttpFixture ('HTTP/1.1 302 Found'+$crlf+'Location: https://outside.example/'+$crlf+'Content-Length: 0'+$crlf+$crlf)
Assert-H2 ($redirect.status -eq 302 -and $redirect.location -eq 'https://outside.example/') 'redirect response is returned as metadata and is never followed'
Reject-H2 { Read-HttpFixture ('HTTP/1.1 200 OK'+$crlf+'Content-Length: 3'+$crlf+'Transfer-Encoding: chunked'+$crlf+$crlf+'abc') } 'Content-Length plus Transfer-Encoding ambiguity is rejected'
Reject-H2 { Read-HttpFixture ('HTTP/1.1 200 OK'+$crlf+'Content-Length: 1'+$crlf+'Content-Length: 1'+$crlf+$crlf+'x') } 'duplicate Content-Length headers are rejected'
Reject-H2 { Read-HttpFixture ('HTTP/1.1 200 OK'+$crlf+'Content-Length: 99'+$crlf+$crlf) 8 } 'declared response body larger than the configured cap is rejected before reading'
Reject-H2 { Read-HttpFixture ('HTTP/1.1 200 OK'+$crlf+'Transfer-Encoding: chunked'+$crlf+$crlf+'ZZ'+$crlf) } 'malformed chunk-size syntax is rejected'
Reject-H2 { Read-HttpFixture ('HTTP/1.1 200 OK'+$crlf+'Transfer-Encoding: chunked'+$crlf+$crlf+'3'+$crlf+'ab') } 'truncated chunk body is rejected'
Reject-H2 { Read-HttpFixture ('HTTP/1.1 200 OK'+$crlf+'Content-Encoding: gzip'+$crlf+'Content-Length: 0'+$crlf+$crlf) } 'unexpected compressed HTTP content is rejected'
Reject-H2 { Read-HttpFixture ('HTTP/1.0 200 OK'+$crlf+'Content-Length: 0'+$crlf+$crlf) } 'non-HTTP/1.1 response protocol is rejected'
Reject-H2 { Read-HttpFixture ('HTTP/1.1 200 OK'+$lf+'Content-Length: 0'+$lf+$lf) } 'bare LF response framing is rejected'
Reject-H2 { Read-HttpFixture ('HTTP/1.1 200 OK'+$crlf+'Bad Header: x'+$crlf+'Content-Length: 0'+$crlf+$crlf) } 'malformed HTTP field names are rejected'
$assertTls=($moduleSource -match 'BeginAuthenticateAsClient\(\$TargetHost,\$null,\[System\.Security\.Authentication\.SslProtocols\]::Tls12,\$true,\$null,\$null\)[\s\S]*?WaitOne\(15000' -and $moduleSource -match 'Complete-GfxOwnedPinnedTlsSession[\s\S]*?-TargetHost \$Uri\.DnsSafeHost' -and $moduleSource -match 'RemoteEndPoint' -and $moduleSource -match 'BeginConnect\(\$endpoint')
Assert-H2 $assertTls 'TLS target hostname and revocation checking remain bound to the numeric-peer-verified socket'
Assert-H2 ($moduleSource -notmatch 'HttpWebRequest|WebRequest::Create|WebProxy|AutomaticDecompression|ServerCertificateValidationCallback') 'transport uses no hostname-resolving HTTP client, proxy or permissive TLS callback'
Assert-H2 ($moduleSource -match 'Accept-Encoding: identity' -and $moduleSource -match 'Connection: close' -and $moduleSource -match 'Tls12') 'request compression is disabled and TLS protocol is explicit'
Assert-H2 ($moduleSource -match 'function Get-GfxOwnedRobotsPolicy[\s\S]*?Invoke-GfxOwnedHttpGet' -and $moduleSource -match 'function Invoke-GfxOwnedCrawl[\s\S]*?Invoke-GfxOwnedHttpGet') 'robots, sitemap and page retrieval share the pinned HTTPS transport entry point'
Assert-H2 ($moduleSource -notmatch 'Start-Process|Invoke-Expression|Add-Type|Import-Module') 'pinned transport introduces no helper process, dynamic code or module dependency'
Write-Host ''
Write-Host ("DGA-GFX-0.5H.2 pinned HTTPS/TLS framing: {0} passed; {1} failed; {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
if($script:Failed -ne 0){exit 1}
exit 0
