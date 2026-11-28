# DGA-GFX-0.5F - pinned model artifact provenance

Increment: DGA-GFX-0.5F candidate
Parent: DGA-GFX-0.5E PR #50
Model: HuggingFaceTB/SmolLM2-135M-Instruct
Target revision: 02e84e7cc564d9c3ca090f978a4da4698ccaac29
Activation: BLOCKED

## 1. Objective

DGA-GFX-0.5F added an online, fixed-revision metadata verifier for operator-staged tokenizer artifacts. The verifier validates staged bytes against the immutable Hugging Face repository commit and exact upstream Git object metadata.

The 0.5F web-search prototype used a third-party search service. That prototype has been superseded and removed by DGA-GFX-0.5G. It is not part of the supported Sharnou search architecture. Do not configure or depend on the old Brave adapter. The supported search implementation is the Sharnou-owned crawler and local index documented in DGA-GFX-0.5G.

## 2. Pinned Hugging Face provenance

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

The five artifact files remain operator-staged. This verifier does not download the model files. It queries fixed Hugging Face revision metadata over HTTPS with redirects disabled and a 1 MiB response cap. Unsupported or missing metadata fails closed.

## 3. Trust and activation gates

A successful provenance check establishes that staged bytes match the exact pinned repository file objects and sizes. It is not a second-person approval and it does not update the canonical artifact lock.

The receipt remains:
- secondReviewerRequired=true
- artifactLockMayBeUpdated=false
- inferenceMayBeEnabled=false
- goldenVectorQualificationRequired=true

A second reviewer must independently inspect the source-object evidence and receipt before any artifact-lock update is proposed.

## 4. Independence boundary

Hugging Face is used here only as the source repository for pinned model data and its file-object metadata. This is not a tokenizer runtime, inference engine, web-search provider, or hosted model API. The Sharnou tokenizer implementation remains Sharnou-owned code. No external tokenizer executable or library is invoked.

A future fully self-contained deployment may replace this model-data source with Sharnou-trained and Sharnou-published weights. This 0.5F provenance increment does not claim model training or native inference.

## 5. Non-goals

- No search-provider API is part of the supported 0.5G architecture.
- No tokenizer package, external model execution, tensor runtime, transformer, KV cache, sampler or inference host is implemented here.
- No artifact-lock self-promotion or inference activation.
- Phase 2B.8/R5 remains independent.
