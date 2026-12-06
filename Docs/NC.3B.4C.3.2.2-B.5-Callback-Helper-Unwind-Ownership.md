# NC.3B.4C.3.2.2-B.5 — Callback/Helper Unwind Ownership and Metadata

## Status

Implementation candidate on branch `nc/nc-3b-4c-3-2-2b5-unwind-ownership`, stacked directly on accepted B.4 source head `915589058e850266659d2695d86c97905d85af63`.

This document is a milestone specification and implementation record. B.5 is not accepted until Windows Server 2025 AMD64 push and pull-request qualification pass on the same exact source SHA, both artifacts are independently audited, and all inherited regressions pass without skips.

## Objective

Make the callback and helper's unwind ownership explicit and independently provable in the final AMD64 PE32+ image. The final raw PE is authoritative. Compiler manifests and ownership ledgers are inputs for consistency checking, not trusted evidence by themselves.

## Required one-to-one ownership

The B.5 fixture contains two distinct compiler-owned nonleaf functions:

- `SharnouSehCallbackHelper`
- `SharnouSehPersonalityNonleaf`

Each must have exactly one matching function-code ownership record, one encoder UNWIND_INFO record, one post-link runtime-function link-map row, and one final PE `.pdata` RUNTIME_FUNCTION row. Each `.pdata` row must have exact BeginAddress/EndAddress boundaries derived from the owned `.text` range and a valid UnwindInfoAddress into `.xdata`.

The previously qualified `SharnouSehPersonality` C1 leaf remains a leaf and must not gain a `.pdata` row.

## UNWIND_INFO encoding

B.5 binds the encoded version-1 UNWIND_INFO to the actual emitted prologue instructions:

- RBP is the frame register, with the frozen frame offset of 15.
- The prologue's nonvolatile pushes are represented in reverse operation order in UNWIND_CODE entries.
- The single fixed stack allocation must encode the exact allocation size in bytes.
- The frame-register establishment and stack allocation operations must use instruction-end CodeOffsets within SizeOfProlog.
- Operand slots, CountOfCodes, DWORD alignment and padding must be correct.
- Handler flags on callback/helper remain zero. The separate EHANDLER owner retains its previously qualified handler mapping.
- Unsupported unwind operations or unrecognized epilogues fail closed.

The verifier independently decodes the final raw `.xdata` records and checks them against both the ledger's prologue-operation records and final machine-code instruction bytes. Normal and failure epilogues must restore RSP and every saved nonvolatile register in reverse order.

## Pre-link versus final PE semantics

The `*.unwindinfo.json` and `*.unwindinfo.bin` are produced by NC.3B.3B before PE integration. Consequently, the encoder manifest's `pe_pdata_emitted`, `pe_xdata_emitted`, and `pe_exception_directory_emitted` values remain false by design.

NC.3B.3C performs final PE integration. B.5 therefore derives the final exception directory, `.pdata`, and `.xdata` directly from the linked PE bytes, and reconciles those raw structures with the post-link `*.unwind-linkmap.json`. The verifier must not reinterpret the pre-link manifest booleans as proof that the final PE has no unwind data.

## Independent static verifier

`Tests/NC3B4C322B5UnwindOwnershipVerifier.py` validates:

1. AMD64 PE32+ headers, section bounds/permissions, exception-directory RVA/size, and raw mappings.
2. Exact one-to-one function identity and boundaries across the ownership ledger, encoder manifest, link map and raw `.pdata`.
3. Raw `.xdata` UNWIND_INFO version, flags, frame register/offset, code slots, operand slots, alignment/padding, opcode and CodeOffset validity.
4. The raw prologue instruction hashes and exact instruction-end boundaries.
5. Stack allocation, nonvolatile push order, total stack delta and 16-byte body alignment.
6. Normal and failure epilogue instruction bytes, including RSP restoration, reverse-order nonvolatile pops and RET.
7. The C1 leaf's continued omission from `.pdata`.
8. The callback's raw E8 rel32 helper call target.
9. The B.4 helper-owned FF 15 RtlUnwindEx callsite, its IAT displacement, and the unconditional E9 quarantine boundary.
10. A deterministic adversarial mutation corpus with stable rejection reason codes.

Each mutation must reach the intended invariant. Enclosing raw section hashes, manifest hashes, and mirrored per-record hashes are recomputed inside the in-memory fixture when needed so the test cannot pass merely because a stale outer digest masks the target corruption.

## Windows OS qualification

`Tests/Test-NC3B4C322B5WindowsRtlVirtualUnwind.ps1` exercises `RtlLookupFunctionEntry` and `RtlVirtualUnwind` for the callback and helper on native Windows AMD64.

For each target, it validates the runtime-function table entry returned by Windows and runs a read-only unwind using a separate synthetic stack and scratch CONTEXT. It verifies the establisher frame, caller RSP/RIP and restored nonvolatile registers. The exception handler callback must not be invoked.

The scratch CONTEXT may be modified by the documented `RtlVirtualUnwind` operation; no borrowed application CONTEXT is read or modified. This is not an OS exception-dispatch test and does not exercise `RtlUnwindEx`.

## Hard safety boundary

B.5 is ownership/metadata verification only. The B.4 `RtlUnwindEx` callsite remains statically present but unreachable and unexecuted.

The following remain disabled:

- RtlUnwindEx invocation or execution.
- Windows exception-dispatch transfer.
- Borrowed CONTEXT mutation.
- Catch landing execution.
- Cleanup and exception-object lifecycle.
- CPUID and XGETBV.

Neither the static verifier nor the Windows RtlVirtualUnwind probe authorizes any of those actions.

## Exact-head acceptance

B.5 must pass both Windows Server 2025 AMD64 push and pull-request workflows on one identical source SHA. Both workflows must run the inherited B.1–B.4 gates and frozen regressions with zero skipped steps.

Acceptance also requires:
- static raw-PE verifier PASS and all negative mutation fixtures rejected with their expected stable reason codes;
- Windows RtlLookupFunctionEntry/RtlVirtualUnwind qualification PASS for both callback/helper functions;
- closed-schema and exact-head/hash binding validation;
- download of both workflow artifacts, SHA-256 verification against GitHub's artifact digests, and independent ZIP/member/evidence inspection.

B.6 #209 remains specification-only and blocked until B.5 is accepted. No B.6 implementation work is authorized by this milestone.
