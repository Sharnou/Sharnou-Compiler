[CmdletBinding()]param()
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2.0
$root=Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'Tools\DevAgent\GfxOwnedWebSearch.psm1') -Force
$script:Passed=0;$script:Failed=0
function Assert-Owned {param([bool]$Ok,[string]$Name)if($Ok){$script:Passed++;Write-Host "PASS: $Name"}else{$script:Failed++;Write-Host "FAIL: $Name"}}
function Reject-Owned {param([scriptblock]$Action,[string]$Name)$bad=$false;try{& $Action}catch{$bad=$true};Assert-Owned $bad $Name}

$temp=Join-Path ([IO.Path]::GetTempPath()) ('sharnou-owned-search-'+[guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($temp)|Out-Null
try {
 $moduleSource=[IO.File]::ReadAllText((Join-Path $root 'Tools\DevAgent\GfxOwnedWebSearch.psm1'))
 Assert-Owned ($moduleSource -notmatch '(?i)brave|api\.search|huggingface|commoncrawl|transformers|onnxruntime|llama\.cpp|tiktoken') 'owned retrieval implementation has no third-party search, tokenizer or inference provider binding'
 Assert-Owned ($moduleSource -notmatch '(?i)Import-Module|Start-Process|Invoke-Expression') 'owned retrieval module is self-contained and does not launch external tools'
 $tokens=ConvertTo-GfxOwnedTokens -Text 'Sharnou Graphics Compiler: Native Graphics, 2026!'
 Assert-Owned (($tokens -join '|') -eq 'sharnou|graphics|compiler|native|graphics|2026') 'owned Unicode lexical tokenizer produces stable terms without external tokenizer'
 $nl=[Environment]::NewLine
 $robotsText=@('User-agent: *','Disallow: /private','Allow: /private/public','Sitemap: https://docs.example.org/sitemap.xml','User-agent: SharnouDevAgent','Disallow: /internal','Allow: /internal/open') -join $nl
 $policy=ConvertFrom-GfxRobotsTxt -Text $robotsText
 Assert-Owned ($policy.groupSelection -eq 'SHARNOUDEVAGENT' -and $policy.rules.Count -eq 2) 'robots parser selects Sharnou-specific group over wildcard group'
 Assert-Owned ((Test-GfxRobotsPathAllowed -Policy $policy -Path '/internal/open/api') -and -not(Test-GfxRobotsPathAllowed -Policy $policy -Path '/internal/private')) 'robots longest-match policy respects allow and disallow directives'
 Assert-Owned ($policy.sitemapUrls.Count -eq 1 -and $policy.sitemapUrls[0] -eq 'https://docs.example.org/sitemap.xml') 'robots sitemap directives are captured without becoming access rules'
 $wildText=@('User-agent: *','Disallow: /blocked*','Allow: /blocked/public$') -join $nl
 $wildPolicy=ConvertFrom-GfxRobotsTxt -Text $wildText
 Assert-Owned ((Test-GfxRobotsPathAllowed -Policy $wildPolicy -Path '/blocked/public') -and -not(Test-GfxRobotsPathAllowed -Policy $wildPolicy -Path '/blocked/private')) 'robots wildcard and end-anchor matching are supported'
 $base=New-Object Uri('https://docs.example.org/guide/index.html')
 $html='<html><head><title>Native Sharnou Compiler</title><script>ignore secret</script><style>.hidden{}</style></head><body><h1>Graphics analysis</h1><p>Sharnou owns the tokenizer and compiler.</p><a href="/guide/next.html">Next</a><a href="https://outside.example/x">External</a><a href="javascript:alert(1)">Bad</a><a href="/query?q=1">Query</a></body></html>'
 $parsed=ConvertFrom-GfxOwnedHtml -Html $html -BaseUri $base
 Assert-Owned ($parsed.title -eq 'Native Sharnou Compiler' -and $parsed.text -match 'Graphics analysis' -and $parsed.text -notmatch 'ignore secret|hidden') 'HTML extractor excludes scripts and styles while retaining readable text'
 Assert-Owned ($parsed.links.Count -eq 1 -and $parsed.links[0] -eq 'https://docs.example.org/guide/next.html') 'link extraction stays same-origin and rejects scripts, external hosts and query URLs'
 $sitemap='<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9"><url><loc>https://docs.example.org/a</loc></url><url><loc>https://docs.example.org/b</loc></url></urlset>'
 $locations=ConvertFrom-GfxOwnedSitemap -Xml $sitemap
 Assert-Owned ($locations.Count -eq 2 -and $locations[1] -eq 'https://docs.example.org/b') 'bounded sitemap XML parser extracts location records'
 Reject-Owned { ConvertFrom-GfxOwnedSitemap -Xml '<!DOCTYPE x [<!ENTITY e SYSTEM "file:///c:/windows/win.ini">]><urlset>&e;</urlset>' } 'external entities and DTD processing are prohibited'

 $hashA='a'*64;$hashB='b'*64
 $documents=@(
  [pscustomobject]@{url='https://docs.example.org/gfx';title='Sharnou Graphics Compiler';text='Sharnou native graphics compiler analysis compiler architecture shader optimization and GPU pipeline.';contentSha256=$hashA;fetchedUtc='2026-11-29T00:00:00Z';etag='';lastModified=''}
  [pscustomobject]@{url='https://docs.example.org/tokenizer';title='Sharnou Native Tokenizer';text='The Sharnou native BPE tokenizer and byte level tokenization implementation is owned by Sharnou.';contentSha256=$hashB;fetchedUtc='2026-11-29T00:00:00Z';etag='';lastModified=''}
  [pscustomobject]@{url='https://docs.example.org/cooking';title='Cooking notes';text='A recipe for roasted vegetables and soup with herbs.';contentSha256=('c'*64);fetchedUtc='2026-11-29T00:00:00Z';etag='';lastModified=''}
 )
 $ranked=Search-GfxOwnedIndex -Documents $documents -Query 'Sharnou native graphics compiler' -MaxResults 3
 Assert-Owned ($ranked.Count -eq 2 -and $ranked[0].url -eq 'https://docs.example.org/gfx') 'local BM25 ranking prefers the most relevant document'
 $context=New-GfxOwnedContext -Results $ranked -Query 'Sharnou native graphics compiler' -MaxCharacters 1800
 Assert-Owned ($context.text -match '\[S1\]' -and $context.text -match 'Trust boundary' -and $context.sources.Count -ge 1 -and $context.characterCount -le 1800) 'LLM context includes source IDs, URLs, provenance hashes and untrusted-data boundary within budget'

 $indexPath=Join-Path $temp 'owned-index.json'
 Save-GfxOwnedWebIndex -IndexPath $indexPath -Documents $documents
 $loaded=@(Read-GfxOwnedWebIndex -IndexPath $indexPath)
 Assert-Owned ($loaded.Count -eq 3 -and $loaded[0].contentSha256 -eq $hashA) 'persistent owned index saves atomically and reloads validated records'
 $result=Search-GfxOwnedWeb -Query 'Sharnou tokenizer' -IndexPath $indexPath
 Assert-Owned ($result.providerDependency -eq 'NONE' -and $result.tokenizerDependency -eq 'NONE' -and $result.inferenceDependency -eq 'NONE' -and $result.results.Count -gt 0) 'offline search and context assembly require no external search, tokenizer or inference provider'
 Reject-Owned { Search-GfxOwnedWeb -Query 'Sharnou' -IndexPath $indexPath -SeedUrls @('http://127.0.0.1/private') -EnableNetwork } 'HTTP and private-address seed URLs are rejected before fetching'
 Reject-Owned { Search-GfxOwnedWeb -Query 'Sharnou' -IndexPath $indexPath -SeedUrls @('https://docs.example.org/?token=secret') -EnableNetwork } 'query-bearing seed URLs are rejected to prevent parameterized crawl expansion'
 Reject-Owned { Search-GfxOwnedWeb -Query 'Sharnou' -IndexPath $indexPath -SeedUrls @('https://docs.example.org') } 'network crawling requires explicit opt-in'
 $badIndex=Join-Path $temp 'bad-index.json'
 [IO.File]::WriteAllText($badIndex,'{"schema":"wrong","documents":[]}',(New-Object Text.UTF8Encoding($false)))
 Reject-Owned { Read-GfxOwnedWebIndex -IndexPath $badIndex } 'unsupported or corrupt index schemas fail closed'
 Reject-Owned { Search-GfxOwnedIndex -Documents $documents -Query '!!!' } 'queries without searchable terms are rejected'
} finally {Remove-Item -LiteralPath $temp -Recurse -Force}
Write-Host ''
Write-Host ("DGA-GFX-0.5G owned web search tests: {0} passed; {1} failed; {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
if($script:Failed -ne 0){exit 1}
exit 0
