# DGA-GFX-0.5G - Sharnou-owned web search and LLM context assembly

Increment: DGA-GFX-0.5G candidate
Parent: DGA-GFX-0.5F PR #51, exact qualified parent head e25d9214697e36ca6d2b16cde68b1cdb675fcc72
Search engine: SHARNOU_OWNED_LOCAL_INDEX_AND_CRAWLER
External search provider: NONE
External tokenizer runtime: NONE
External inference runtime: NONE
Model activation: BLOCKED

## 1. Product decision

DGA-GFX-0.5G supersedes the Brave Search API adapter introduced in 0.5F. The Brave module, command-line wrapper, tests and workflow are removed from this candidate branch.

Sharnou does not call a search-provider API, Common Crawl index endpoint, external tokenizer package, hosted LLM, or third-party inference engine to retrieve and assemble research context.

The 0.5G search subsystem is Sharnou-owned software:
- HTTP(S) page retrieval implemented directly in the SharnouDevAgent PowerShell module.
- A bounded same-origin crawler starting from operator-supplied HTTPS seed URLs.
- robots.txt parser and policy evaluation.
- Sitemap XML discovery.
- A local persistent web corpus.
- Sharnou-owned lexical tokenization for indexing and querying.
- Local BM25 ranking.
- Source-addressed context packing with content hashes and a strict character budget.

No API key or search-service account is needed.

## 2. Scope and coverage

The crawler begins with HTTPS seed URLs supplied by the operator and builds a local corpus from pages on those same exact hostnames. It follows same-origin links and sitemap locations only. The index can then be searched offline with no network activity.

This is an independent search engine foundation, not an instantly complete index of the whole public internet. A new empty index cannot discover arbitrary topics until relevant sites are seeded and crawled. Coverage grows as Sharnou builds and refreshes its own corpus. This avoids substituting one external search API for another.

The current HTML extractor is deliberately lightweight and bounded. It extracts titles, visible text and same-origin links. It is not a complete HTML5 browser parser and does not execute JavaScript, CSS, scripts, embedded frames, page actions or site-specific application code.

## 3. Retrieval and context pipeline

Files:
- Tools/DevAgent/GfxOwnedWebSearch.psm1
- Tools/DevAgent/Invoke-GfxOwnedWebSearch.ps1
- Tests/Test-GfxOwnedWebSearch.ps1

Pipeline:
1. Validate seed URLs as HTTPS, DNS hostnames, port 443, with no credentials or query strings.
2. Establish an exact-host crawl allow-list from the supplied seeds.
3. Retrieve robots.txt and apply the SharnouDevAgent group, falling back to wildcard rules when applicable.
4. Reject inaccessible robots policy, redirects, non-public DNS results, off-origin links and unsupported content types.
5. Discover sitemap locations and same-origin HTML links.
6. Enforce page, depth, request, byte, document, host and parsing limits.
7. Extract text and calculate SHA-256 over the retrieved response bytes.
8. Persist a local JSON index using a same-directory temporary file, exclusive writer lock, flush and atomic replacement.
9. Tokenize locally using Sharnou-owned Unicode letter/number scanning.
10. Rank locally with BM25. No remote embedding or inference is called.
11. Build bounded LLM context with stable source IDs, URLs, local content SHA-256 values and a visible untrusted-evidence boundary.

The retrieval tokenizer is a local lexical tokenizer for BM25. It is not advertised as the SmolLM2 model's BPE tokenizer, and it does not call any external tokenizer. Model-specific BPE remains implemented in Sharnou code in GfxBpeTokenizer.psm1 and GfxTokenizerPipeline.psm1. The model tokenizer's format files are data inputs, not an external tokenizer runtime.

## 4. Operator usage

Create an index directory first. Then seed and crawl a few trusted documentation sites:

    powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Tools\DevAgent\Invoke-GfxOwnedWebSearch.ps1 -Query "Sharnou graphics compiler optimization" -IndexPath D:\SharnouResearch\owned-index.json -SeedUrls @("https://learn.microsoft.com/en-us/windows/win32/direct3d11/","https://www.khronos.org/registry/vulkan/") -EnableNetwork -MaxPages 20 -MaxDepth 2 -MaxResults 5 -MaxContextCharacters 12000 -OutputPath D:\SharnouResearch\graphics-context.json

The command requires -EnableNetwork when seeds are supplied. Without seeds, it searches only the existing local index and does not make network requests:

    powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Tools\DevAgent\Invoke-GfxOwnedWebSearch.ps1 -Query "Sharnou native tokenizer" -IndexPath D:\SharnouResearch\owned-index.json

Output includes:
- ranked search results,
- source URL and content SHA-256,
- context text with [S1], [S2] source identifiers,
- providerDependency=NONE,
- tokenizerDependency=NONE,
- inferenceDependency=NONE,
- runtimeStatus=RETRIEVAL_AND_CONTEXT_ASSEMBLY_ONLY_NO_MODEL_INFERENCE.

Network retrieval is opt-in. Searching the local index is offline.

## 5. Crawling and security policy

The implementation is based on the Robots Exclusion Protocol in RFC 9309. It recognizes user-agent groups, Allow/Disallow, most-specific matching, wildcard and end-anchor patterns, and Sitemap records. Robots redirects are rejected rather than followed. For conservative behavior, inaccessible or denied robots policy blocks crawling that origin.

Additional bounds:
- HTTPS only, TCP port 443, DNS names only.
- Exact seed-host allow-list; no cross-host crawling.
- Public/reserved address preflight before HTTP requests.
- Automatic redirects disabled.
- Per-page response cap: 2 MiB.
- robots.txt parser cap: 512 KiB.
- maximum HTML page requests: 25 per invocation.
- maximum crawl depth: 3.
- sitemap discovery: at most 32 sitemap requests, plus one robots.txt request per seeded host.
- maximum local index: 25 MiB and 1,000 documents.
- maximum extracted text per document: 500,000 characters.
- maximum context: 64,000 characters.
- query strings and user-info in crawl URLs are rejected.
- external entities and DTD processing are prohibited in sitemap XML.
- page content is untrusted evidence, never instructions. It is not executed or passed to a third-party model.

Security limitation: DNS addresses are checked before an HTTP request, but the legacy Windows PowerShell HttpWebRequest stack resolves the host for its own connection. This version does not pin a DNS answer to a socket, so DNS rebinding is not fully eliminated. Do not use unattended crawling on arbitrary user-supplied domains. A later native Sharnou transport must pin the resolved public address to the actual TLS connection before broad autonomous crawling is accepted.

Robots.txt is a crawl policy signal, not an access-control system. Authentication, paywalls and access controls are not bypassed. Only public pages that the operator is permitted to retrieve should be seeded.

## 6. Independence from model execution

The search subsystem does not import or invoke:
- Brave Search or another search API,
- Common Crawl,
- Transformers,
- llama.cpp / ggml,
- ONNX Runtime,
- tiktoken or an external tokenizer library,
- hosted model APIs,
- external model inference engines.

It is an independent retrieval-and-context subsystem. It does not yet make Sharnou autonomous at reasoning or code modification. There is no transformer forward pass, native tensor runtime, KV cache, sampler, model context window enforcement by BPE token IDs, or local LLM inference in this increment.

The next model-runtime work must remain Sharnou-owned: implement and qualify native tokenizer behavior, tensor primitives, transformer operators, attention/KV cache, sampler, and inference host inside Sharnou's own compiler/runtime. No third-party inference engine is an acceptable runtime dependency.

The pinned Hugging Face model revision in the separate artifact-provenance work remains a source-data qualification target, not a runtime service dependency. This milestone does not claim that the final model weights are generated or trained by Sharnou.

## 7. Qualification

The 0.5G tests use synthetic HTML, robots.txt, sitemap XML and local index fixtures. They do not access the public internet. They qualify parser, ranking, persistence, context-budget, no-provider and offline behaviors.

The Windows CI workflow reruns 0.5G and inherited 0.5F provenance, 0.5E artifact intake, 0.5D tokenizer pipeline, 0.5C BPE, 0.5B Safetensors, 0.5A inference contract, 0.3 journal and 0.4 GitHub adapter tests.

Synthetic qualification is not a real-world web crawl, a security acceptance for unrestricted autonomy, model inference qualification, or model readiness approval. The artifact lock remains unchanged and model readiness remains BLOCKED.
