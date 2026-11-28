# DGA-GFX-0.5D - complete tokenizer pipeline reference slice

Increment: DGA-GFX-0.5D candidate - bounded tokenizer JSON reader and end-to-end text pipeline.
Parent: DGA-GFX-0.5C PR #48, exact qualified head 77d56c801b69b4cfceb332bf7f7f2db894d3635b.
Candidate model: HuggingFaceTB/SmolLM2-135M-Instruct at immutable revision 02e84e7cc564d9c3ca090f978a4da4698ccaac29.
Activation: BLOCKED.

## 1. Verified tokenizer specification

The pinned tokenizer JSON declares:
- normalizer is null.
- pre-tokenizer is Sequence(Digits(individual_digits=true), ByteLevel(add_prefix_space=false, trim_offsets=true, use_regex=true)).
- BPE model with vocabulary and ordered merges. Dropout, unknown-token fallback, byte fallback and ignored merges are disabled.
- ByteLevel decoder.
- Added special tokens with explicit IDs and flags.

The pinned tokenizer config declares GPT2Tokenizer, vocab_size 49152, add_prefix_space=false, 17 added-token records and a chat-template string. Its model_max_length is 2048; this config limit must not be conflated with the model's positional embedding capacity.

## 2. Implemented in this candidate

- Bounded UTF-8 tokenizer JSON reader with a 16 MiB default cap, reparse-point rejection, strict UTF-8, duplicate JSON object-key rejection through the qualified 0.5B JSON scanner, and strict component/field validation.
- Validation of the candidate normalizer, two-stage pre-tokenizer, ByteLevel decoder and BPE options.
- Bounded vocabulary, contiguous unique IDs, merge count and merge-shape validation.
- Added-token table validation against vocabulary IDs.
- Separate tokenizer_config reader that cross-checks tokenizer class, vocab size, each added-token ID/content/flag and preserves the chat template as inert metadata.
- GPT-2 ByteLevel regex segmentation after individual Unicode-number isolation.
- Complete ordinary-text flow: digit isolation, ByteLevel regex, reversible byte-to-Unicode mapping, ranked BPE and token IDs.
- Longest-match special-token extraction before pre-tokenization. Recognition is opt-in through RecognizeSpecialTokens. Default text encoding treats special-token-looking strings as ordinary text.
- Strict UTF-8 decoding through the existing byte-level decoder.
- Input-character and output-token caps.

## 3. Safety and implementation semantics

- No tokenizer or chat-template content is executed.
- Chat-template rendering is not implemented. The string is returned as inert metadata.
- This candidate accepts the pinned profile's added-token flags only when single_word, lstrip, rstrip and normalized are false. A changed flag is rejected rather than approximated.
- Special-token recognition is explicitly opt-in; callers must consciously authorize a string to become its dedicated special-token ID.
- The PowerShell implementation is a reference/qualification oracle, not production native Sharnou compiler code.
- Artifact hashes remain pending. The actual upstream tokenizer and tokenizer-config files were inspected at the immutable revision but were not locally downloaded, independently hashed or qualified. Add hashes to the 0.5B lock only after independent local recomputation.
- No upstream tokenizer artifact contents are embedded in this repository.

## 4. Not implemented

- Chat-template execution or a template language runtime.
- Native Sharnou compiler tokenizer implementation.
- Token offset tracking, alignment maps, batch encoding, padding/truncation policies, pair-sequence post-processing and arbitrary AddedToken flag behavior.
- Tensor kernels, transformer, KV cache, sampler, native model host or inference.

## 5. Qualification requirements

The synthetic 0.5D suite validates algorithms and strict input contracts. Windows qualification must also rerun all inherited DGA-GFX-0.5C, 0.5B, 0.5A, 0.3 journal and 0.4 adapter suites on the exact final PR head.

Synthetic fixtures do not establish byte-for-byte compatibility with the actual 49,152-entry upstream tokenizer. Independent artifact hashes and model-specific golden vectors remain separate blockers. Readiness remains BLOCKED. Phase 2B.8/R5 remains an independent security boundary.
