# NC.3B.4C.3.2.2-B.6 — Independent Raw-PE Callback/Helper Verifier

## Status and dependency

B.6 is the next implementation milestone after B.5. Its exact predecessor is the accepted B.5 source commit:

`0883ac18dc27f0c337446ed82a791ad813b4ace6`

B.6 work must be based on that exact commit, and the B.5 commit must remain an ancestor of every B.6 candidate. B.6 remains **IMPLEMENTATION CANDIDATE / NOT YET WINDOWS-QUALIFIED** until Windows Server 2025 AMD64 push and pull-request runs pass on one identical B.6 source SHA, both artifacts are downloaded and inspected, and the second evidence validator passes on both artifacts.

B.7 (#210) remains blocked until B.6 is accepted. This specification does not authorize dispatcher-entry observation or any transfer operation.

## Objective

Independently prove from the final linked AMD64 PE32+ byte stream that the callback/helper ABI, function ownership, unwind metadata, import bindings, and B.4 quarantine contract agree with the accepted predecessor evidence. The PE bytes are the source of truth. Sidecars, manifests, ledgers, and predecessor reports are untrusted claims until reconciled with raw bytes.

## Implementation isolation

`Tests/NC3B4C322B6IndependentRawPEVerifier.py` is a separately maintained verifier. It uses only the Python standard library and does not import or call Stage0 compiler code, B.5 verifier code, emitters, serializers, PE layout routines, or metadata writers. Its decoder is intentionally restricted to the emitted AMD64 instruction subset. Unknown encodings, ambiguous instruction boundaries, unsupported control flow, and unmapped references fail closed with stable `B6_*` reason codes.

The parser independently handles:

- DOS and PE signatures, AMD64 machine identity, PE32+ optional header, alignment, image/header bounds and data directories.
- Section names, raw and virtual ranges, permissions, overlap checks, and unambiguous RVA-to-file mapping.
- Export directory names/ordinals/function RVAs and forwarder rejection.
- Import descriptors, DLL/symbol names, ILT/IAT correspondence, terminators, and exact imported-symbol set.
- Base relocations, including accepted relocation type and target bounds.
- The exception directory, every `.pdata` `RUNTIME_FUNCTION`, and referenced `.xdata` `UNWIND_INFO` records, handler payloads, code slots and padding.
- Function ownership ranges, actual instruction boundaries, relative branch targets, RIP-relative references, and control-flow reachability.

## Positive proof obligations

1. **PE identity and layout.** The image is AMD64 PE32+. All relevant sections and directories are bounded, non-overlapping, mapped unambiguously, and have admitted permissions. `.text` is executable/non-writable, `.idata` writable/non-executable, and read-only metadata sections are not writable or executable.
2. **Imports and exports.** The required `KERNEL32.dll!RaiseException` and `KERNEL32.dll!RtlUnwindEx` imports are independently derived from the raw descriptors and thunks. The intended callback export resolves to its owned function start. The helper remains internal. No export may alias the B.4 quarantine island.
3. **Ownership and runtime functions.** The final `.pdata` rows map one-to-one to the expected nonleaf function ownership and post-link link map. Rows must be sorted, non-overlapping, complete, and map to valid `.xdata`. Callback and helper are distinct, compiler-owned functions. The C1 `SharnouSehPersonality` leaf remains absent from `.pdata`.
4. **Unwind metadata.** Independently decode each raw `UNWIND_INFO` header, version/flags, prologue size, frame register/offset, unwind slots, operands, code offsets, alignment, handler RVA and handler data. Cross-check raw records with the pre-link manifest, link map and ownership evidence. Compare code offsets and operation semantics against actual prologue instruction bytes. Unsupported forms are rejected rather than guessed.
5. **Callback ABI.** Prove from emitted instructions that all four incoming opaque pointer arguments are homed as full-width qwords, then forwarded unchanged in declaration order to the distinct internal helper using the Win64 RCX/RDX/R8/R9 mapping. Reject 32-bit truncation, pointer dereferences, substitutions, or incorrect helper targets.
6. **Stack discipline.** Derive callback/helper stack deltas from instructions and unwind records. Verify balanced restoration, 16-byte pre-CALL alignment, ordinary-call shadow space, and the B.4 helper's exact 48-byte call area.
7. **B.4 six-argument contract.** Independently derive the six staged `RtlUnwindEx` arguments: RCX original EstablisherFrame, RDX owner-local landing RVA, R8 original ExceptionRecord, R9 fixed sentinel, `[RSP+0x20]` original ContextRecord, and `[RSP+0x28]` NULL.
8. **Quarantine.** Reconstruct reachable control flow from all admitted function/leaf entries and declared exceptional/failure roots. Prove the exact B.4 helper-owned `FF 15` callsite is unreachable because the `E9 rel32` branch-around reaches the exact post-island continuation. Reject any direct branch, RIP-relative address, export, function entry, relocation, or ledger edge into the island. If an edge cannot be resolved, the result is failure/indeterminate, never PASS.
9. **Inherited C1 bytes.** Confirm the accepted C1 leaf's native manifest/export byte binding remains consistent and that its no-`.pdata` design is preserved.

The PE contains inherited import callsites outside the B.4 helper quarantine. The verifier reports the complete indirect-import-call inventory. Its claim is deliberately scoped to the helper-owned B.4 staged callsite; it does not claim every `RtlUnwindEx` import callsite in the image is unreachable.

## Adversarial corpus

The verifier generates single-invariant mutations and one combined-corruption fixture. The current candidate corpus contains **63 expected rejections**, including malformed PE signatures/headers, machine/magic mismatch, truncated input, overlapping or overflowing section ranges, executable/writable permission violations, import/IAT/relocation corruption, missing/duplicate/overlapping/gapped `.pdata` entries, invalid `.xdata` operation/header/operand/handler data, callback/helper pointer-register and call-target corruption, 32-bit pointer homes, B.4 argument-source/stack-offset/call-area corruption, missing callback shadow space, indirect control flow, quarantine aliases, stale predecessor hashes/provenance, B.5/B.4 failure or unsafe safety flags, and combined malformed input.

Each fixture records its input SHA-256, verifier result, and stable rejection code. The test harness checks the intended reason code, not merely a nonzero exit status. Mutation-mode parsing disables only the outer PE digest identity check so that the intended structural invariant is exercised; all relevant parser, instruction, directory, sidecar and semantic checks remain active.

## Independent evidence validation

`Tests/Validate-NC3B4C322B6Evidence.py` is a second validation implementation and does not import the B.6 verifier. It validates the closed Draft 2020-12 schema, exact source/predecessor identity, raw PE SHA-256/size, verifier SHA, sidecar and manifest cross-hashes, B.4/B.5 provenance, schema hashes, mutation corpus completeness, runtime-function count, C1 leaf exclusion, argument layout, and the precise quarantine claim. It requires every safety flag to be explicitly false.

Schema:

`Schemas/NC3B/NC3B4C322B6-RawPE-Verification-v1.schema.json`

## Hard safety boundary

The B.6 verifier is read-only. It must not invoke or execute `RtlUnwindEx`, enter the Windows exception dispatcher, edit a borrowed `CONTEXT`, perform an OS-mediated transfer, execute a catch landing or cleanup, manage exception-object lifetime, or execute CPUID/XGETBV. All corresponding evidence flags must be explicitly false. No B.6 assertion authorizes B.7 or C3.2.2-C.

## Exact-head Windows acceptance

B.6 acceptance requires all of the following on the same final source SHA:

- Accepted B.5 source commit `0883ac18dc27f0c337446ed82a791ad813b4ace6` is an ancestor.
- Windows Server 2025 AMD64 push and pull-request jobs both complete successfully, with no skipped required steps.
- All inherited B.1–B.5 and frozen regression gates pass.
- The independent raw-PE verifier passes all positive assertions and rejects every adversarial fixture with its expected stable reason code.
- The independent evidence validator passes schema, provenance, raw PE, sidecar, and hash cross-checks.
- The push and pull-request artifacts are downloaded, their ZIP digests checked against GitHub's digests, and all relevant members independently inspected. Their final PE hashes must agree.

Only after all acceptance conditions are met may B.6 be marked accepted and B.7 (#210) become eligible. PRs remain draft until this qualification and audit is complete.
