# H.4.0-D.5 - Leaf-Function, Large-Frame and Stack-Probe OS-Unwind Qualification

**Status:** IMPLEMENTATION CANDIDATE / EXACT-HEAD WINDOWS QUALIFICATION PENDING  
**Parent:** D.4 qualified candidate, PR #66  
**Base branch:** \`devagent-gfx-h4-0d-windows-os-unwind-20261129\`  
**D.5 branch:** \`devagent-h4-d5-leaf-large-frame-20261129\`

## 1. Objective

Close the remaining D.5 OS-unwind coverage gap by qualifying three distinct AMD64 cases through the actual Windows x64 unwinder:

1. A true leaf function with no static \`.pdata\` entry.
2. A non-leaf function whose fixed stack allocation is greater than one page but remains within the scaled \`UWOP_ALLOC_LARGE\` representation.
3. A non-leaf function whose fixed allocation exceeds \`0x7FFF8\`, requiring the 32-bit \`UWOP_ALLOC_LARGE\` payload and stack probing across many pages.

The test must prove runtime behavior, not merely that the PE contains plausible metadata.

## 2. Leaf-function contract

The compiler-owned \`__sharnou_chkstk\` helper is a leaf routine: it uses only volatile R10/R11 and flags, leaves RSP unchanged, does not call another function, and has no .pdata row.

The D.5 native probe performs these operations:

1. Set ControlPc to the actual helper code address.
2. Call the real \`RtlLookupFunctionEntry\` and require a null function entry.
3. Prepare a bounded AMD64 CONTEXT plus a bounded synthetic leaf stack whose top qword is a known return address.
4. Call the real eight-position SDK-qualified \`RtlVirtualUnwind\` with a null FunctionEntry.
5. Require the OS leaf rule to load RIP from [RSP], advance RSP by eight bytes, and preserve RBP, RBX, RSI, RDI and R12-R15.
6. Verify surrounding context and synthetic-stack canaries.

The synthetic stack is used only to provide a deterministic, bounded return slot to the native OS unwinder. The ControlPc is the compiler-generated stack-probe leaf itself, and the no-row property is independently checked in the PE table.

## 3. Large-frame and stack-probe contracts

The generated D.5 test source contains two separate functions. The test runner generates the local declarations deterministically, so the frame sizes are derived by Stage0's normal frame planner rather than hard-coded into machine code.

| Frame category | Generated locals | Required metadata |
|---|---:|---|
| Scaled allocation | 400 | \`UWOP_ALLOC_LARGE\`, OpInfo=0, scaled 16-bit size |
| Far allocation | 17,000 | \`UWOP_ALLOC_LARGE\`, OpInfo=1, 32-bit size payload |

For both functions:
- Stage0 must execute its actual \`__sharnou_chkstk\` helper before the fixed \`SUB RSP\`.
- The helper must touch each required stack page while preserving its documented volatile/nonvolatile register contract.
- Windows \`RtlLookupFunctionEntry\` must resolve the generated function's static PE function-table row.
- Windows \`RtlVirtualUnwind\` must recover the independent physical caller RIP/RSP/RBP oracle and all seven nonvolatile GPR values.
- The emitted \`.pdata\` and \`.xdata\` must agree with the actual decoded frame allocation.

The large case must exceed \`0x7FFF8\` but remain within the compiler's current 1-MiB frame limit. The scaled case must be at least 0x1000 and no greater than 0x7FFF8.

## 4. Native probe and output contract

\`Stage0/SharnouCompiler.ps1\` adds \`sh_win64_os_unwind_d5_probe()\`, callable only with zero arguments. It is a compiler-owned builtin using the existing H.4.0-C signature-driven native-call planner and the D.1/D.2 bounded CONTEXT contract.

Expected success markers:
- \`601,602,603,604\`: far-frame body unwind, leaf null lookup, leaf OS unwind, guard completion.
- \`701,702,703,704\`: scaled-frame body unwind, leaf null lookup, leaf OS unwind, guard completion.
- Final program results: \`1,1\`.

A failed phase returns a non-success result and the last phase code. No skipped or auto-accepted case is permitted.

## 5. Independent PE validation

The test independently reads the final emitted PE32+ image and verifies:
- AMD64 machine type and bounded PE section layouts.
- Exactly three static RUNTIME_FUNCTION records for the generated entry point and the two test functions.
- Sorted, in-range .pdata entries and in-range .xdata RVAs.
- Version 1, flags 0, 21-byte prolog and RBP frame-register metadata.
- Correct decoding of both \`UWOP_ALLOC_LARGE\` forms and their actual frame sizes.
- The \`__sharnou_chkstk\` helper lies outside every static RUNTIME_FUNCTION range.
- Strict verifier rejection of a truncated exception directory, unsupported UNWIND_INFO version and out-of-section RUNTIME_FUNCTION range.

The independent PE parser is supporting evidence. Acceptance still requires successful execution of the real Windows OS lookup/unwind API sequence.

## 6. Required regression preservation

The D.5 exact-head Windows workflow must preserve and pass:
- H.1/H.2/H.3 transport, ABI and TLS regression gates.
- H.4.0-B stack-probe/unwind and runtime ABI.
- H.4.0-C typed planner, generated-call marshalling and native import marshalling.
- D.1 bounded CONTEXT and typed OS import contract.
- D.2 one-frame OS unwind.
- D.3 nested-frame OS unwind and seven nonvolatile GPR restoration.
- D.4 25 ControlPc prologue/body/epilogue matrix.
- Existing DGA-GFX 0.3, 0.4 and 0.5A-G regression gates.
- Model-readiness blocked gate.

D.2, D.3 and D.4 implementations are not to be weakened or rewritten as part of D.5.

## 7. Security and scope boundaries

D.5 adds no dynamic function-table registration, custom unwinder, arbitrary DLL, new process authority, networking, TLS, HTTP/crawling, model inference, model-controlled process execution, credentials, broker authority or model-readiness transition.

The compiler's actual final PE import table remains authoritative. The stack probe is a bounded compiler-generated helper, not a general-purpose process or memory API.

## 8. Exact-head acceptance

D.5 is accepted only when:
1. The Windows x64 workflow passes on the exact PR head SHA.
2. All expected D.5 markers appear in exact order, followed by final results 1 and 1.
3. Both large-frame body unwinds pass through the real Windows lookup and virtual-unwind APIs.
4. The leaf lookup returns NULL for the generated helper and NULL-entry virtual unwind restores RIP/RSP and preserves all nonvolatile register sentinels.
5. The PE parser decodes both large-allocation encodings and confirms the helper has no .pdata row.
6. The independent PE verifier accepts the positive image and rejects every malformed negative image.
7. Every inherited same-head H.1/H.2/H.3/H.4.0-B/C/D.1-D.4 gate passes.

A green static suite alone is insufficient. A successful compiler exit alone is insufficient. D.5 is not final H.4.0-D or ABI acceptance; H.4.0-E baseline provenance and H.4.0-F final foundation reconciliation remain mandatory.

## 9. Primary Microsoft references

- [x64 exception handling](https://learn.microsoft.com/en-us/cpp/build/exception-handling-x64): a missing runtime-function table entry is treated as a leaf frame; the unwind procedure obtains the return address from [RSP] and advances RSP by eight.
- [x64 prolog and epilog](https://learn.microsoft.com/en-us/cpp/build/prolog-and-epilog): stack allocations greater than one page require probing before allocation.
- [RtlLookupFunctionEntry](https://learn.microsoft.com/en-us/windows/win32/api/winnt/nf-winnt-rtllookupfunctionentry): returns NULL when no function-table entry corresponds to the ControlPc.
- [RtlVirtualUnwind](https://learn.microsoft.com/en-us/windows/win32/api/winnt/nf-winnt-rtlvirtualunwind): native virtual-unwind entry point. This repository retains the selected Windows SDK eight-argument declaration validated by D.2-D.4 runtime tests, while the Learn page's HandlerData prose discrepancy remains recorded for final ABI reconciliation.
