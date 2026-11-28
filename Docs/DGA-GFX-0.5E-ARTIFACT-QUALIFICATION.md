# DGA-GFX-0.5E - offline tokenizer artifact intake and cross-file qualification

Increment: DGA-GFX-0.5E candidate  
Parent: DGA-GFX-0.5D PR #49, exact qualified head 6be9070510681cc0ccd71e18392a09fd71e531de  
Model: HuggingFaceTB/SmolLM2-135M-Instruct  
Target revision: 02e84e7cc564d9c3ca090f978a4da4698ccaac29  
Activation: BLOCKED

## 1. Objective

DGA-GFX-0.5E separates artifact acquisition from artifact qualification. It adds an offline verifier for an operator-staged bundle. It does not download model files, trust mutable branch URLs, modify the canonical artifact lock, or promote locally observed hashes into trusted upstream pins.

The target bundle contains five files:
- tokenizer.json
- tokenizer_config.json
- vocab.json
- merges.txt
- special_tokens_map.json

The pinned Hugging Face repository exposes these files at the immutable model revision. The repository browser shows approximate display sizes only; those rounded figures are not used as byte-count pins. Exact sizes and SHA-256 values must come from local file bytes and independent upstream provenance.

## 2. Implemented

Tools/DevAgent/GfxTokenizerArtifactQualification.psm1 and its CLI perform:

1. Exact expected-file checks with per-file upper bounds.
2. Intake-root, file-path containment and reparse-point rejection.
3. Strict UTF-8 and duplicate-key-aware JSON loading through the qualified tokenizer reader.
4. Full local SHA-256 and exact byte-count measurement for each of the five files.
5. tokenizer.json and tokenizer_config.json structural validation using DGA-GFX-0.5D.
6. Exact key/value comparison between the tokenizer's embedded BPE vocabulary and standalone vocab.json.
7. Ordered merge-by-merge comparison between tokenizer.json and merges.txt, including the GPT-2 BPE version header.
8. Special-token ID/content/flag cross-checks between tokenizer JSON, tokenizer config and special_tokens_map.json.
9. A receipt written outside the source bundle, with no source file mutation.

Example operator invocation from the repository root:

powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Tools\DevAgent\Invoke-GfxTokenizerArtifactQualification.ps1 -ArtifactRoot D:\SharnouModelIntake\SmolLM2-135M-Instruct -OutputPath D:\SharnouModelIntake\receipts\smollm2-tokenizer-receipt.json

The artifact files must first be staged by an operator using the exact immutable revision. This verifier itself is offline and performs no network retrieval.

## 3. Provenance and trust boundary

A local SHA-256 proves the bytes currently present in the staged file. It does not prove which repository, revision or upstream object supplied those bytes.

Consequently, the receipt records:
- targetRevision: intended immutable revision for the profile.
- sourceRevisionVerified=false.
- upstreamSha256=null.
- upstreamDigestEvidence=NOT_OBTAINED.
- qualificationState=LOCAL_STRUCTURE_AND_HASHES_OBSERVED_UPSTREAM_DIGESTS_NOT_PINNED.

The receipt cannot update artifact-lock.v1.json, enable inference, or claim model readiness. A second reviewer must independently establish upstream provenance and digest evidence before any lock change is proposed. No self-acceptance path exists.

## 4. Pinned profile details

The immutable revision's tokenizer configuration reports GPT2Tokenizer, vocabulary size 49,152 and model maximum length 2,048. The tokenizer config contains 17 added-token decoder records (IDs 0 through 16); special_tokens_map.json identifies two additional special tokens separately from BOS/EOS/PAD/UNK. All relevant added-token flags are explicitly false in the pinned files. These facts are profile-validation expectations, not locally verified file hashes.

Do not substitute current main-branch metadata for the pinned revision.

## 5. Security and non-goals

- No HTTP client, URL fetch, external process, shell, dynamic library, model execution, or tokenizer/template execution is included.
- No downloaded artifact is committed to the repository.
- No source artifact is rewritten or normalized.
- No receipt is written inside the artifact intake directory.
- The receipt is an observation record, not a signed attestation.
- No tensor kernel, transformer, KV cache, sampler, native model runtime or inference is implemented.
- Native Sharnou tokenizer implementation remains a later compiler/ABI-gated increment.
- DGA-GFX readiness remains BLOCKED; Phase 2B.8/R5 remains independent.

## 6. Qualification

The synthetic test bundle verifies artifact measurement, cross-file agreement, duplicate-key rejection, missing/mismatched-file rejection, output-path separation and the blocked trust state. Windows CI also reruns the inherited DGA-GFX-0.5D, 0.5C, 0.5B, 0.5A, 0.3 journal and 0.4 adapter suites.

Synthetic qualification does not establish the digest or provenance of the real upstream tokenizer bundle. Real-file qualification remains pending operator staging and independent review.
