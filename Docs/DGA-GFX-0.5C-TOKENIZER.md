# DGA-GFX-0.5C - Sharnou-owned tokenizer core

Increment: DGA-GFX-0.5C candidate - byte-level BPE reference core.
Parent: DGA-GFX-0.5B PR #47, head 15477f1ae69fc8e75c72850cce1e2aaf9f7b2828.
Model: HuggingFaceTB/SmolLM2-135M-Instruct at immutable revision 02e84e7cc564d9c3ca090f978a4da4698ccaac29.
Activation: BLOCKED.

## Objective
Establish an independently testable tokenizer algorithm boundary owned by Sharnou. This increment adds a Windows PowerShell 5.1 reference oracle for GPT-2 reversible byte-to-Unicode conversion, ranked BPE merges, vocabulary ID mapping and reverse decoding. It does not import a third-party tokenizer or inference runtime.

The core accepts one already-pretokenized segment. This is deliberate: the exact GPT-2 regex pre-tokenizer and normalization pipeline are separate compatibility surfaces. Whitespace splitting is not a valid substitute.

## Implemented
- Strict UTF-8 to GPT-2 reversible byte alphabet and inverse mapping.
- Merge-rank selection in tokenizer-file order; left-to-right application of the selected pair.
- Exact vocabulary lookup; unknown symbols and IDs fail closed.
- Duplicate vocabulary IDs rejected during decode.
- Bounded synthetic algorithm tests including multibyte Unicode round trip.
- No external inference runtime, native compiler API assumption, network, process launch, shell, dynamic library or model tool authority.

## Not implemented / not qualified
- Actual tokenizer.json and tokenizer_config.json bytes are not downloaded, locally hashed or parsed. Their byte counts and SHA-256 remain pending in the 0.5B lock.
- Exact GPT-2 regex pre-tokenizer, normalizer, special-token longest-match recognition and token flags are not implemented.
- Chat-template parsing/rendering is not implemented.
- The module is a PowerShell qualification oracle, not production native Sharnou code.
- No tensor kernels, transformer, KV cache, sampler, native model host or inference.

## Next sequence
1. Owner-controlled intake of tokenizer and tokenizer-config at the immutable revision; independently compute exact byte count and SHA-256.
2. Inspect and pin the tokenizer JSON normalizer, pre-tokenizer, BPE options, added-token flags, vocab and merge count.
3. Implement the GPT-2 regex pre-tokenizer with golden vectors for contractions, Unicode letters, digits, punctuation, whitespace and non-BMP characters.
4. Implement special-token longest-match recognition and lstrip/rstrip/single_word/normalized semantics. User text must never gain control-token authority accidentally.
5. Add exact model golden vectors for encode/decode and chat-template boundaries.
6. Port to native Sharnou only after the language and ABI prove bounded byte arrays, UTF-8, ownership, checked arithmetic, file I/O and Windows x64 ABI semantics. Do not invent Sharnou APIs or use Python, Node, C++, llama.cpp, Transformers or ONNX Runtime.

Tokenizer data remains untrusted input. Bound file size, vocabulary, merge count, token length and allocations. DGA-GFX readiness remains BLOCKED; Phase 2B.8/R5 remains independent.
