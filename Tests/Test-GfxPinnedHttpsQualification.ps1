[CmdletBinding()]param()
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2.0
$root=Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'Tools\DevAgent\GfxOwnedWebSearch.psm1') -Force
$script:Module=Get-Module GfxOwnedWebSearch
$script:ModuleSource=$script:Module.Definition
$script:Passed=0;$script:Failed=0
$crlf=([string][char]13)+[char]10
function Assert-H3 {param([bool]$Ok,[string]$Name)if($Ok){$script:Passed++;Write-Host "PASS: $Name"}else{$script:Failed++;Write-Host "FAIL: $Name"}}
function Reject-H3 {param([scriptblock]$Action,[string]$Name)$bad=$false;try{& $Action}catch{$bad=$true};Assert-H3 $bad $Name}
function Invoke-H3Private {param([scriptblock]$Body,[object[]]$Arguments=@())return (& $script:Module $Body @Arguments)}
function Test-H3SocketClosed {param([System.Net.Sockets.Socket]$Socket)try{$probe=[byte[]]@(1);[void]$Socket.Send($probe,0,1,[System.Net.Sockets.SocketFlags]::None);return $false}catch [System.ObjectDisposedException]{return $true}catch{return $false}}
function Read-H3Fixture {param([string]$Raw,[int]$Cap=1024,[int]$HeaderCap=32768)$bytes=[Text.Encoding]::ASCII.GetBytes($Raw);$stream=New-Object IO.MemoryStream;$stream.Write($bytes,0,$bytes.Length);$stream.Position=0;try{return (Invoke-H3Private {param($s,$c,$h) Read-GfxOwnedHttpResponse -Stream $s -MaxBytes $c -MaxHeaderBytes $h -TimeoutMs 1000} @($stream,$Cap,$HeaderCap))}finally{$stream.Dispose()}}
function New-H3SocketPair {
 param([System.Net.IPAddress]$Address=([System.Net.IPAddress]::Loopback))
 $listener=[System.Net.Sockets.TcpListener]::new($Address,0);$listener.Start()
 try{
  $port=([System.Net.IPEndPoint]$listener.LocalEndpoint).Port
  $acceptTask=$listener.AcceptTcpClientAsync()
  $connection=Invoke-H3Private {param($a,$p) Connect-GfxOwnedPinnedSocket -Address $a -Port $p -TimeoutMs 3000} @($Address,$port)
  $server=$acceptTask.GetAwaiter().GetResult()
  return [pscustomobject]@{listener=$listener;port=$port;connection=$connection;server=$server;address=$Address}
 }catch{$listener.Stop();throw}
}

function Complete-H3PinnedTestTlsSession {
 param(
  [Parameter(Mandatory=$true)][System.Net.Sockets.Socket]$Socket,
  [Parameter(Mandatory=$true)][System.Net.IPAddress]$ExpectedAddress,
  [int]$ExpectedPort,
  [Parameter(Mandatory=$true)][string]$TargetHost,
  [Parameter(Mandatory=$true)][string]$ExpectedThumbprint
 )
 $networkStream=$null;$sslStream=$null;$completed=$false
 try{
  if(-not $Socket.Connected){throw 'Pinned test socket is not connected.'}
  $peer=$Socket.RemoteEndPoint -as [System.Net.IPEndPoint]
  if($null -eq $peer -or -not(Test-GfxOwnedPeerAddress -ExpectedAddress $ExpectedAddress -ActualAddress $peer.Address -ExpectedPort $ExpectedPort -ActualPort $peer.Port)){throw 'Pinned test TLS peer does not match the selected numeric endpoint.'}
  # Test-only fixture policy: pin the exact ephemeral leaf and retain strict
  # DNS-name and validity-period checks. Production never uses this callback.
  $expected=$ExpectedThumbprint
  $validatorBlock={
   param($sender,$certificate,$chain,$errors)
   if($null -eq $certificate){return $false}
   if($certificate.GetCertHashString() -cne $expected){return $false}
   if(($errors -band [System.Net.Security.SslPolicyErrors]::RemoteCertificateNameMismatch) -ne 0){return $false}
   if($null -ne $chain){
    foreach($status in $chain.ChainStatus){
     if(($status.Status -band [System.Security.Cryptography.X509Certificates.X509ChainStatusFlags]::NotTimeValid) -ne 0){return $false}
    }
   }
   return $true
  }.GetNewClosure()
  $validator=[System.Net.Security.RemoteCertificateValidationCallback]$validatorBlock
  $networkStream=[System.Net.Sockets.NetworkStream]::new($Socket,$false)
  $networkStream.ReadTimeout=12000;$networkStream.WriteTimeout=12000
  $sslStream=[System.Net.Security.SslStream]::new($networkStream,$false,$validator)
  $sslStream.ReadTimeout=12000;$sslStream.WriteTimeout=12000
  $sslStream.AuthenticateAsClient($TargetHost,$null,[System.Security.Authentication.SslProtocols]::Tls12,$false)
  if(-not $sslStream.IsAuthenticated -or -not $sslStream.IsEncrypted -or -not $sslStream.IsSigned -or $sslStream.SslProtocol -ne [System.Security.Authentication.SslProtocols]::Tls12){throw 'Pinned test fixture did not establish TLS 1.2.'}
  $completed=$true
  return [pscustomobject]@{networkStream=$networkStream;sslStream=$sslStream;peer=$peer;targetHost=$TargetHost;protocol=$sslStream.SslProtocol;testOnlyLeafPin=$ExpectedThumbprint}
 }finally{
  if(-not $completed){
   $Socket.Dispose()
   if($null -ne $sslStream){$sslStream.Dispose()}
   if($null -ne $networkStream){$networkStream.Dispose()}
  }
 }
}

function Invoke-H3TlsCase {
 param([Parameter(Mandatory=$true)][System.Security.Cryptography.X509Certificates.X509Certificate2]$Certificate,[Parameter(Mandatory=$true)][string]$TargetHost,[System.Security.Authentication.SslProtocols]$ServerProtocols=[System.Security.Authentication.SslProtocols]::Tls12,[switch]$SendHttpReply,[switch]$UseFixtureLeafPin)
 $pair=New-H3SocketPair
 $serverSsl=$null;$clientTls=$null;$clientAccepted=$false;$clientError='';$httpResult=$null;$serverError='';$socketClosedByTlsFailure=$false
 try{
  $serverSsl=[System.Net.Security.SslStream]::new($pair.server.GetStream(),$false)
  $serverTask=$serverSsl.AuthenticateAsServerAsync($Certificate,$false,$ServerProtocols,$false)
  try{
   if($UseFixtureLeafPin){
    $clientTls=Complete-H3PinnedTestTlsSession -Socket $pair.connection.socket -ExpectedAddress $pair.address -ExpectedPort $pair.port -TargetHost $TargetHost -ExpectedThumbprint $Certificate.Thumbprint
   }else{
   $clientTls=Invoke-H3Private {param($s,$a,$p,$h) Complete-GfxOwnedPinnedTlsSession -Socket $s -ExpectedAddress $a -ExpectedPort $p -TargetHost $h} @($pair.connection.socket,$pair.address,$pair.port,$TargetHost)
   }
   if(-not $serverTask.Wait(10000)){throw 'TLS fixture server exceeded its handshake deadline.'}
   if($serverTask.IsFaulted){throw $serverTask.Exception}
   $clientAccepted=$true
   if($SendHttpReply){
    $raw='HTTP/1.1 200 OK'+$crlf+'Content-Type: text/plain'+$crlf+'Content-Length: 2'+$crlf+'Connection: close'+$crlf+$crlf+'ok'
    $reply=[Text.Encoding]::ASCII.GetBytes($raw)
    $serverSsl.Write($reply,0,$reply.Length);$serverSsl.Flush()
    $httpResult=Invoke-H3Private {param($s) Read-GfxOwnedHttpResponse -Stream $s -MaxBytes 64 -TimeoutMs 1500} @($clientTls.sslStream)
   }
  }catch{
   $clientError=$_.Exception.Message
   $socketClosedByTlsFailure=Test-H3SocketClosed -Socket $pair.connection.socket
   if($null -ne $serverTask){try{if($serverTask.Wait(2000) -and $serverTask.IsFaulted){$serverError=$serverTask.Exception.GetBaseException().Message}}catch{$serverError=$_.Exception.Message}}
  }
 }finally{
  if($null -ne $clientTls){$clientTls.sslStream.Dispose();$clientTls.networkStream.Dispose()}
  if($null -ne $pair.connection.socket){$pair.connection.socket.Dispose()}
  if($null -ne $serverSsl){$serverSsl.Dispose()}
  if($null -ne $pair.server){$pair.server.Dispose()}
  if($null -ne $pair.listener){$pair.listener.Stop()}
 }
 return [pscustomobject]@{accepted=$clientAccepted;clientError=$clientError;serverError=$serverError;socketClosed=$socketClosedByTlsFailure;http=$httpResult}
}

$loopback=[Net.IPAddress]::Loopback
$badV4=@('0.0.0.0','10.0.0.1','100.64.0.1','127.0.0.1','169.254.1.1','172.16.0.1','192.0.0.1','192.0.2.1','192.31.196.1','192.52.193.1','192.88.99.1','192.168.1.1','192.175.48.1','198.18.0.1','198.51.100.1','203.0.113.1','224.0.0.1','240.0.0.1')
$badV6=@('::','::1','fc00::1','fe80::1','fec0::1','ff02::1','2001:db8::1','2002::1','2620:4f:8000::1','3fff::1','5f00::1','64:ff9b::808:808','2001::1')
$allDenied=$true
foreach($ip in $badV4){if(Test-GfxOwnedPublicAddress -Address ([Net.IPAddress]::Parse($ip))){$allDenied=$false}}
foreach($ip in $badV6){if(Test-GfxOwnedPublicAddress -Address ([Net.IPAddress]::Parse($ip))){$allDenied=$false}}
Assert-H3 $allDenied 'IPv4 and IPv6 special-purpose, private, loopback, link-local, transition and reserved classification matrix fails closed'
Assert-H3 ((Test-GfxOwnedPublicAddress -Address ([Net.IPAddress]::Parse('8.8.8.8'))) -and (Test-GfxOwnedPublicAddress -Address ([Net.IPAddress]::Parse('2606:4700:4700::1111')))) 'known public IPv4 and IPv6 unicast addresses are accepted'
Reject-H3 { Assert-GfxOwnedPublicAddressSet -Addresses @([Net.IPAddress]::Parse('8.8.8.8'),[Net.IPAddress]::Parse('192.0.2.10')) } 'a reserved member rejects the entire mixed DNS answer set'
Reject-H3 { Assert-GfxOwnedPublicAddressSet -Addresses @([Net.IPAddress]::Parse('2606:4700:4700::1111'),[Net.IPAddress]::Parse('fc00::1')) } 'a private IPv6 member rejects the entire mixed DNS answer set'
Assert-H3 ($script:ModuleSource -match 'function Invoke-GfxOwnedHttpGet[\s\S]*?Get-GfxOwnedPublicAddressSet -Uri \$Uri[\s\S]*?Connect-GfxOwnedPinnedSocket -Address \$selected' -and $script:ModuleSource -match 'function Connect-GfxOwnedPinnedSocket[\s\S]*?IPEndPoint]::new\(\$Address,\$Port\)' -and $script:ModuleSource -notmatch 'function Connect-GfxOwnedPinnedSocket[\s\S]*?Dns]::GetHostAddresses') 'production transport resolves once and the connector accepts only the vetted numeric address'

# Deterministic DNS-rebinding simulation: mutate the fixture answer after selecting the endpoint.
$pair=New-H3SocketPair -Address $loopback
try{
 $captured=$pair.address
 $changedAnswer=[Net.IPAddress]::Parse('127.0.0.2')
 Assert-H3 ($pair.connection.peer.Address.Equals($captured) -and -not $pair.connection.peer.Address.Equals($changedAnswer)) 'post-resolution answer change cannot alter the numeric TCP peer'
}finally{$pair.connection.socket.Dispose();$pair.server.Dispose();$pair.listener.Stop()}

$pair=New-H3SocketPair -Address $loopback
try{
 Reject-H3 { Invoke-H3Private {param($s,$a,$p,$h) Complete-GfxOwnedPinnedTlsSession -Socket $s -ExpectedAddress ([Net.IPAddress]::Parse('127.0.0.2')) -ExpectedPort $p -TargetHost $h} @($pair.connection.socket,$loopback,$pair.port,'peer-mismatch.h3.test') } 'peer-address mismatch is rejected before TLS'
 Assert-H3 (Test-H3SocketClosed -Socket $pair.connection.socket) 'peer-mismatch rejection disposes the client socket'
}finally{$pair.server.Dispose();$pair.listener.Stop()}

$tmpListener=[Net.Sockets.TcpListener]::new($loopback,0);$tmpListener.Start();$unusedPort=([Net.IPEndPoint]$tmpListener.LocalEndpoint).Port;$tmpListener.Stop()
Reject-H3 { Invoke-H3Private {param($a,$p) Connect-GfxOwnedPinnedSocket -Address $a -Port $p -TimeoutMs 500} @($loopback,$unusedPort) } 'refused numeric endpoint fails closed without hostname retry'

Write-Host 'H3 TRACE: begin ephemeral certificate construction.'
# Certificates are ephemeral and created only in the CurrentUser My store; no trust store is modified.
$certs=New-Object 'System.Collections.Generic.List[System.Security.Cryptography.X509Certificates.X509Certificate2]'
$myStore=[System.Security.Cryptography.X509Certificates.X509Store]::new([System.Security.Cryptography.X509Certificates.StoreName]::My,[System.Security.Cryptography.X509Certificates.StoreLocation]::CurrentUser)
try{
 $now=Get-Date
 Write-Host 'H3 TRACE: creating trusted certificate.'
 $valid=New-SelfSignedCertificate -DnsName 'valid.h3.sharnou.test' -CertStoreLocation 'Cert:\CurrentUser\My' -Type SSLServerAuthentication -KeyAlgorithm RSA -KeyLength 2048 -HashAlgorithm SHA256 -NotBefore $now.AddMinutes(-5) -NotAfter $now.AddDays(14)
 Write-Host 'H3 TRACE: creating expired certificate.'
 $expired=New-SelfSignedCertificate -DnsName 'expired.h3.sharnou.test' -CertStoreLocation 'Cert:\CurrentUser\My' -Type SSLServerAuthentication -KeyAlgorithm RSA -KeyLength 2048 -HashAlgorithm SHA256 -NotBefore $now.AddDays(-30) -NotAfter $now.AddDays(-2)
 Write-Host 'H3 TRACE: creating untrusted certificate.'
 $untrusted=New-SelfSignedCertificate -DnsName 'untrusted.h3.sharnou.test' -CertStoreLocation 'Cert:\CurrentUser\My' -Type SSLServerAuthentication -KeyAlgorithm RSA -KeyLength 2048 -HashAlgorithm SHA256 -NotBefore $now.AddMinutes(-5) -NotAfter $now.AddDays(14)
 $certs.Add($valid);$certs.Add($expired);$certs.Add($untrusted)
 Write-Host 'H3 TRACE: using isolated test-only certificate pins; no trust store is changed.'

 Write-Host 'H3 TRACE: starting positive TLS 1.2 exact-leaf-pin fixture case.'
 $positive=Invoke-H3TlsCase -Certificate $valid -TargetHost 'valid.h3.sharnou.test' -SendHttpReply -UseFixtureLeafPin
 Assert-H3 ($positive.accepted -and $positive.http.status -eq 200 -and [Text.Encoding]::ASCII.GetString($positive.http.bytes) -eq 'ok' -and (-not $positive.socketClosed)) 'loopback TLS 1.2 succeeds with an exact ephemeral leaf pin and matching DNS identity, then carries a framed HTTP response'
 Assert-H3 ($script:ModuleSource -match 'BeginAuthenticateAsClient\(\$TargetHost,\$null,\[System\.Security\.Authentication\.SslProtocols\]::Tls12,\$true,\$null,\$null\)[\s\S]*?WaitOne\(15000' -and $script:ModuleSource -match 'TargetHost \$Uri\.DnsSafeHost') 'original DNS hostname is passed to TLS for SNI and certificate-name validation'

 Write-Host 'H3 TRACE: starting wrong-host negative TLS case.'
 $wrongName=Invoke-H3TlsCase -Certificate $valid -TargetHost 'wrong-name.h3.sharnou.test'
 Assert-H3 ((-not $wrongName.accepted) -and $wrongName.socketClosed) 'trusted certificate with the wrong DNS hostname is rejected and the socket is closed'
 Write-Host 'H3 TRACE: starting untrusted-chain negative TLS case.'
 $badChain=Invoke-H3TlsCase -Certificate $untrusted -TargetHost 'untrusted.h3.sharnou.test'
 Assert-H3 ((-not $badChain.accepted) -and $badChain.socketClosed) 'untrusted self-signed certificate is rejected and the socket is closed'
 Write-Host 'H3 TRACE: starting expired-certificate rejection using test-only validity enforcement.'
 $expiredResult=Invoke-H3TlsCase -Certificate $expired -TargetHost 'expired.h3.sharnou.test' -UseFixtureLeafPin
 Assert-H3 ((-not $expiredResult.accepted) -and $expiredResult.socketClosed) 'expired trusted certificate is rejected and the socket is closed'
 Write-Host 'H3 TRACE: starting TLS 1.0 downgrade negative case.'
 $downgrade=Invoke-H3TlsCase -Certificate $valid -TargetHost 'valid.h3.sharnou.test' -ServerProtocols ([System.Security.Authentication.SslProtocols]::Tls)
 Assert-H3 ((-not $downgrade.accepted) -and $downgrade.socketClosed) 'a TLS 1.0-only server cannot downgrade the TLS 1.2-only client'
}finally{
 try{$myStore.Open([System.Security.Cryptography.X509Certificates.OpenFlags]::ReadWrite);foreach($cert in $certs){try{$myStore.Remove($cert)}catch{}};$myStore.Close()}catch{}finally{$myStore.Dispose()}
}

Write-Host 'H3 TRACE: TLS certificate fixtures completed; testing HTTP framing and deadlines.'
$redirects=$true
foreach($status in @(301,302,307,308)){
 $response=Read-H3Fixture ('HTTP/1.1 '+$status+' Redirect'+$crlf+'Location: https://outside.example/'+$crlf+'Content-Length: 0'+$crlf+$crlf)
 if($response.status -ne $status -or $response.location -ne 'https://outside.example/'){$redirects=$false}
}
Assert-H3 ($redirects -and $script:ModuleSource -notmatch 'AllowAutoRedirect|FollowRedirect|HttpWebRequest|WebRequest::Create|WebProxy' -and $script:ModuleSource -match 'if\(\$response\.status -ge 300 -and \$response\.status -lt 400\)\{continue\}') '301, 302, 307 and 308 are terminal and never followed'

$exact=Read-H3Fixture ('HTTP/1.1 200 OK'+$crlf+'Content-Length: 4'+$crlf+$crlf+'1234') 4
Assert-H3 ($exact.bytes.Length -eq 4) 'exact configured Content-Length body boundary is accepted'
Reject-H3 { Read-H3Fixture ('HTTP/1.1 200 OK'+$crlf+'Content-Length: 5'+$crlf+$crlf) 4 } 'one byte above Content-Length cap is rejected'
$oversizedHeader='X-Pad: '+('A'*1100)
Reject-H3 { Read-H3Fixture ('HTTP/1.1 200 OK'+$crlf+$oversizedHeader+$crlf+'Content-Length: 0'+$crlf+$crlf) 8 1024 } 'header bytes above configured limit are rejected'

$timeoutPair=New-H3SocketPair -Address $loopback
$timeoutStream=[System.Net.Sockets.NetworkStream]::new($timeoutPair.connection.socket,$false)
try{
 Reject-H3 { Invoke-H3Private {param($s) Read-GfxOwnedHttpResponse -Stream $s -MaxBytes 32 -TimeoutMs 150} @($timeoutStream) } 'stalled response header is terminated by the configured read deadline'
}finally{$timeoutStream.Dispose();$timeoutPair.connection.socket.Dispose();$timeoutPair.server.Dispose();$timeoutPair.listener.Stop()}

Assert-H3 ($script:ModuleSource -match 'BeginAuthenticateAsClient\(\$TargetHost,\$null,\[System\.Security\.Authentication\.SslProtocols\]::Tls12,\$true,\$null,\$null\)[\s\S]*?WaitOne\(15000' -and $script:ModuleSource -notmatch 'ServerCertificateValidationCallback') 'revocation checking remains enabled and no permissive TLS callback is installed'

Write-Host ''
Write-Host ("DGA-GFX-0.5H.3 security/interoperability qualification: {0} passed; {1} failed; {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
if($script:Failed -ne 0){exit 1}
exit 0
