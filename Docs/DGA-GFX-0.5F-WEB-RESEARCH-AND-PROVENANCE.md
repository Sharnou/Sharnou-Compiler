# DGA-GFX-0.5F - bounded web research and pinned artifact provenance

Increment: DGA-GFX-0.5F candidate
Parent: DGA-GFX-0.5E PR #50, exact qualified parent head 8dce995ac1494d041dd4fd196513c8896bfd8cdb
Model: HuggingFaceTB/SmolLM2-135M-Instruct
Target revision: 02e84e7cc564d9c3ca090f978a4da4698ccaac29
Activation: BLOCKED

## 1. Objective

DGA-GFX-0.5F adds two separately controlled network capabilities:

1. Optional web search for engineering research through the Brave Search API.
2. Exact-revision Hugging Face model metadata retrieval to verify operator-staged tokenizer artifact bytes against upstream Git object IDs or LFS SHA-256 values.

Network activity is opt-in. The default research operation is offline and makes no request. The provenance command requires an explicit -EnableNetwork switch. No arbitrary URL, host, script, browser extension, shell, or subprocess can be supplied to either network adapter.

## 2. Optional web search

Files:
- Tools/DevAgent/GfxWebResearch.psm1
- Tools/DevAgent/Invoke-GfxWebResearch.ps1
- Tests/Test-GfxWebResearch.ps1

Provider: Brave Search Web Search API.

The adapter:
- Uses the fixed HTTPS endpoint https://api.search.brave.com/res/v1/web/search.
- Reads its API key only from the process environment variable SHARNOU_BRAVE_SEARCH_API_KEY.
- Never writes the API key to a file, receipt, output, or log.
- Requires explicit -EnableNetwork and a configured key.
- Bounds query length, word count, result count, response bytes, title length and snippet length.
- Disables HTTP redirects and rejects non-HTTPS result URLs.
- Emits titles, URLs and snippets as UNTRUSTED_EXTERNAL_CONTENT.
- Does not fetch result pages, execute snippets, load code, follow embedded instructions, modify source, or grant permissions.

Example:

    powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Tools\DevAgent\Invoke-GfxWebResearch.ps1 -Query 'Sharnou compiler graphics optimization architecture' -EnableNetwork -Count 8 -Country EG -SearchLanguage en -OutputPath D:\SharnouResearch\graphics-search.json

Set SHARNOU_BRAVE_SEARCH_API_KEY in the process environment using a secret manager or protected operator environment before the command. Do not commit it or place it in source code. Without a key, the command returns PROVIDER_NOT_CONFIGURED and makes no network request. Without -EnableNetwork, it returns OFFLINE_BY_POLICY.

The Brave API requires an API key in the X-Subscription-Token header. The provider plan and request usage may have a cost; review the provider account before enabling repeated automated searches.

## 3. Pinned Hugging Face provenance

Files:
- Tools/DevAgent/GfxHubArtifactProvenance.psm1
- Tools/DevAgent/Invoke-GfxHubArtifactProvenance.ps1
- Tests/Test-GfxHubArtifactProvenance.ps1

The provenance client requests only this fixed metadata resource:

    https://huggingface.co/api/models/HuggingFaceTB/SmolLM2-135M-Instruct/revision/02e84e7cc564d9c3ca090f978a4da4698ccaac29?blobs=true

It requires the returned commit SHA to equal the full pinned revision. For each of the five required files it validates:
- Exactly one matching repository inventory entry.
- Exact upstream and local byte count.
- Local file path containment and reparse-point rejection.
- If Hub LFS metadata provides SHA-256, a direct local SHA-256 match.
- Otherwise, a local Git blob SHA-1 recomputed over the canonical Git object header and file bytes, matched against the Hub blob ID.
- A local SHA-256 measurement for the artifact receipt.

The five files remain operator-staged. This increment does not download model artifacts. The Hub metadata API is queried over HTTPS with redirects disabled and a 1 MiB response cap. Unsupported or missing metadata fails closed.

Example, after staging the five files using the immutable revision:

    powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Tools\DevAgent\Invoke-GfxHubArtifactProvenance.ps1 -ArtifactRoot D:\SharnouModelIntake\SmolLM2-135M-Instruct -OutputPath D:\SharnouModelIntake\receipts\smollm2-provenance-receipt.json -EnableNetwork

The receipt is written outside the artifact directory. The source files are never modified.

## 4. Trust and activation gates

A successful online provenance check means the staged bytes match the exact pinned Hub file objects and sizes. It is not a second-person approval and it does not update the canonical artifact lock.

The receipt remains:
- secondReviewerRequired=true
- artifactLockMayBeUpdated=false
- inferenceMayBeEnabled=false
- goldenVectorQualificationRequired=true

The artifact lock remains unchanged. The actual tokenizer artifacts must be staged and the online provenance command must be run before any real-artifact claim is made. Synthetic tests prove the verifier's logic only; they are not model artifact qualification.

## 5. Security and non-goals

- Network is disabled by default.
- Search provider endpoint and Hugging Face metadata origin are fixed in code.
- No user-defined URL, redirect target, arbitrary HTTP client, web page execution, external process, shell, code download, DLL loading or dynamic import is allowed.
- Search result text is untrusted data, never instructions.
- No web result may automatically authorize a code edit, workflow change, model download, dependency addition or security-boundary change.
- No arbitrary prompt is sent to a third-party LLM.
- No tensor execution, native tokenizer, transformer, KV cache, sampler or inference is implemented.
- Golden vectors from an independently executed reference tokenizer remain a separate qualification requirement.
- Phase 2B.8/R5 remains independent.

## 6. Qualification

The 0.5F tests use synthetic HTTP response objects and synthetic Git/LFS metadata. They do not call the internet, use a provider secret, download model files, or establish the real model's current artifact hashes.

The Windows workflow reruns the 0.5F web research and Hub provenance suites plus every inherited suite from 0.5E, 0.5D, 0.5C, 0.5B, 0.5A, 0.3 and 0.4. Exact-head CI is required before this increment can be considered qualified.
