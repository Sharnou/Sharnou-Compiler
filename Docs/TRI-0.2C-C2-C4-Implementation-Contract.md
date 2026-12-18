# TRI-0.2C C.2–C.4 Implementation Contract

Baseline: `5ce3fe63d2927ab31dc56fec44b976e32e93cc20`  
Branch: `a4-d/tri-0-2c-bounded-com-vtable-20261218`

This document records the accepted C.1 and C.2 gates and governs the remaining C.3 and C.4 qualification work.

## C.1 disposition

C.1 is ACCEPTED at `5ce3fe63d2927ab31dc56fec44b976e32e93cc20`. Run #33 (`50346546779`) completed successfully on both Windows Server 2022 jobs: exact-head C.1 plus inherited TRI-0.2A/B, and clean downloaded-source replay.

The downloaded `tri-0-2c-c1-evidence` archive SHA-256 is `ae6f4652ef488a6429cc9ae65a349fdd7040cacbb919c5d28bc545ba7b601978`; the downloaded `tri-0-2c-c1-clean-replay` archive SHA-256 is `5f6aa8a96cdcc6204e8c59b0e15c8a5c7bffb0325aa9e4490effa6c12cc467da`. Both match GitHub artifact digests. The exact-source archive digest matches package-info and SHA256SUMS; all manifest entries were recomputed successfully.

The AST-binding report and clean AST replay confirm 16 interfaces, 26/26 method contracts, 10 resolved method calls, one flow-positive fixture, ten flow-negative fixtures, `source_call_ownership_flow_integrated=true`, `source_map_lease_flow_integrated=true`, and all three execution flags false (`machine_code_lowering`, `generated_pe_image`, `native_runtime_executed`). The separate type-semantic report deliberately sets the two flow flags false because it is the isolated type/identity/ledger suite; the AST-binding report is the flow integration evidence. Preserve that distinction in future reporting.

## C.2 — bounded Win64 COM vtable-call lowering


**Disposition: ACCEPTED** at 0f46c9be677c8f3c6d4e5326d685e0f818b92871.

Workflow run 50392663463 completed successfully on both Windows Server 2022 jobs:

- Exact-head job 155474442362: C.2 generated PE/callsite suite, C.1 AST-only regression, evidence packaging, and upload all passed.

- Clean downloaded-source replay job 155475346766: exact-source archive validation, C.2 replay, C.1 AST-only replay, and replay-artifact upload all passed.

The exact-head artifact is tri-0-2c-c2-exact-head-evidence (artifact 17269830609, 2,349,656 bytes). The clean replay artifact is tri-0-2c-c2-clean-source-replay (artifact 17269362011, 19,055 bytes). Both were downloaded. The exact-source archive SHA-256 is 8f664f048d68ab872cdb39f8e971f3ea4e69b7fc9c9e1e445ff98986905fa595; the generated PE SHA-256 is c129814cb1532f3a1d172b0a18b32d359d1adab74e969a501b13b7c400260cdd; the sidecar SHA-256 is 2f06056308b8ffa223a1006ae88fa142c31f212b00b60a6bed64cceb2ca54124. All package SHA256SUMS entries were recomputed successfully. The clean replay C.2 report and callsite sidecar, and the C.1 replay report, were byte-identical to exact-head outputs.

Independent inspection of the downloaded raw artifacts confirmed 43 emitted callsites covering all 26 frozen contracts. All 43 callsite sequence, dispatch and indirect-call byte ranges and hashes matched raw .text; ABI placements matched the manifest; Map, CreateInputLayout, and IASetVertexBuffers used six ABI arguments and 0x30-byte frames with stack arguments at 0x20 and 0x28; ClearState slot 110 used displacement 0x370 and bytes 41 FF 92 70 03 00 00; both registered 16-byte IIDs matched raw .rdata; all nine ComOut<T> zero-initialized local-cell, LEA-address, and R10/R11 copyback sequences matched raw .text; and all 25 framed functions had corresponding .pdata/.xdata unwind records. The C.2 report records nine negative cases, including default-mode syntax rejection, manifest-bound array length, and a pre-frame COM-010 Map-lease rejection.

C.2 qualifies bounded machine-code lowering and generated PE evidence only. native_runtime_executed=false is intentional. It does not qualify runtime COM dispatch; C.3 and C.4 remain separate gates.

### Opt-in boundary
- Add a dedicated executable lowering switch, separate from `-Tri02cComAstOnly`.
- Keep C.1 AST-only mode isolated and pre-emission.
- Permit COM parser nodes only in C.1 AST-only or explicit C.2 lowering mode; reject them in ordinary builds.
- Run C1 ownership analysis before executable emission. Any ownership diagnostic must prevent PE creation.
- Keep the frozen 16-interface/26-method registry authoritative; no arbitrary slot or function pointer calls.

### ABI planning
Construct a compiler-owned Win64 signature from each resolved COM method:
- ABI ordinal 0 is `this`, a 64-bit pointer in RCX.
- Manifest parameters follow in declaration order.
- Call the existing `Get-SharnouWin64CallPlan` with the complete argument count including `this`.
- Require AMD64, MicrosoftX64, non-variadic, supported integer/pointer classes, exact parameter ordinals, and exact type/width/signedness agreement.
- Require 32-byte shadow space and a 16-byte-aligned outgoing frame.

For Map, CreateInputLayout, and IASetVertexBuffers the manifest defines five explicit parameters, so the ABI count is six including `this`: RCX=this, RDX=parameter 1, R8=parameter 2, R9=parameter 3, [RSP+0x20]=parameter 4, [RSP+0x28]=parameter 5. The planner should produce a 0x30-byte outgoing frame. Derive this from the manifest and planner, not method-name special cases.

### Argument lowering
Evaluate each source argument exactly once into compiler temporary slots before populating argument registers:
- `ComRef<T>`: load the validated 64-bit interface pointer value.
- `ComOut<T>`: allocate an 8-byte cell in a 16-byte-aligned compiler scratch slot, zero-initialize it, and pass its address with `LEA RAX,[RBP-disp32]`; never pass the cell contents. After the indirect call, copy the resulting pointer back to the function's caller-owned `ComOut<T>` cell using volatile R10/R11 without clobbering EAX (HRESULT/ULONG). This preserves the accepted C.1 cell ownership model while giving each native call a fresh zeroed output cell.
- `RegisteredIID<T>`: pass the address of a 16-byte read-only GUID blob. Encode Windows GUID memory byte order, not ASCII text.
- `NativeStructRef<T>`: pass only its compiler-validated address/value.
- `ComRefArray<T>`, `NativeU32ArrayRef`, `NativeBufferDataRef<U8>`, `NullOnly<T>`, and `NullOnlyArray<T>`: use only existing compiler-owned validated representations; enforce manifest count/maximum bounds and NativeBuffer capacity; reject unproven pointers.
- Scalars: follow the planner's width and signedness extension.

After staging, set ABI registers/stack slots, load the vtable pointer into R10 using `MOV R10,[RCX]`, then call exactly `[R10 + (vtable_slot * 8)]`. Keep the HRESULT low 32 bits in EAX and preserve signed-return semantics. Restore RSP and temporary depth on all exits.

### Callsite sidecar
Emit a compiler-authored annotation for each COM call containing source commit/hash, contract ID, receiver symbol/interface, declaring interface, inheritance, slot and displacement, argument provenance/types/ordinals/placements, outgoing frame/shadow/stack/alignment facts, code offsets for staging/frame/vtable load/call/release/return, exact call bytes, and sequence SHA-256. This is evidence metadata only, not an independent verifier.

## C.3 — independent PE verifier

Implement `Tools/Verify-Tri02cComVtablePe.py` using Python standard library only. Parse raw PE bytes independently; do not import compiler internals or trust sidecar offsets without checking them against the PE.

Verify:
- DOS/PE headers, AMD64, PE32+, section bounds, data directories, and checked RVA-to-file-offset conversion;
- .text/.rdata ranges and exact source/image hash binding;
- callsite/function containment and non-overlap;
- receiver load, R10 vtable base, indirect-call opcode and exact slot displacement;
- every register and stack argument placement against the frozen contract and independent ABI recomputation;
- 32-byte shadow space, complete outgoing frame, 16-byte callsite alignment;
- HRESULT result handling in EAX;
- ComOut local-cell allocation/zero-init, address staging, caller-cell copyback offsets/bytes/hash, and 8-byte alignment;
- RegisteredIID address and exact 16-byte GUID bytes;
- .pdata/.xdata coverage and unwind operations matching emitted prologues.

Adversarial raw-PE mutations must cover slot displacement, receiver register/base, call opcode/target, every argument register/stack offset, shadow space/frame/alignment, HRESULT handling, output-cell address/value confusion, IID bytes/address, function/callsite bounds, .pdata/.xdata pointers, and unwind/prologue mismatch. Mutate PE bytes independently of sidecar metadata; test sidecar-only and PE-only mutations.

Reject truncation, integer overflow, malformed ranges, overlaps, unsupported contracts, unknown slots, bad instruction bytes, bad placements, invalid unwind data, and any unverified provenance.

## C.4 — Sharnou-generated deterministic COM probe

The generated caller and deterministic vtable/target methods must be emitted by Sharnou's compiler path and executed on Windows Server 2022. Do not substitute a handwritten C/C++ helper DLL, third-party COM server, GPU device, driver dependency, or report-only test.

The implementation must explicitly provide valid function addresses in the vtable. A static absolute-address vtable in .rdata requires matching PE base relocations; alternatively, build writable vtable storage at runtime using compiler-emitted address materialization. Never place unrelocated absolute code pointers in a PE image.

Runtime targets must record and validate actual receiver/argument values and return controlled results for:
- IUnknown QueryInterface, AddRef, Release;
- CreateBuffer with output-cell writes, HRESULT success and failure;
- Present with scalar placement and signed HRESULT propagation;
- Map with six ABI arguments including this, stack arguments 4/5, mapped-structure pointer, success/failure;
- matching Unmap resource/subresource;
- IASetInputLayout, VSSetShader, PSSetShader, IASetVertexBuffers, IASetIndexBuffer, OMSetRenderTargets.

The runtime trace must originate in generated target methods and validate pointers against the actual probe object, output cells, IID blobs, structures, and arrays.

## Gate order and acceptance

1. C.2 emits a PE plus positive and negative call-lowering fixtures; exact-head and clean-source Windows runs pass.
2. C.3 independently decodes that PE and passes raw-byte adversarial mutations; sidecar is not its oracle.
3. C.4 executes the generated caller against the generated vtable and validates captured arguments and return behavior.
4. Each stage packages raw inputs, outputs, exact source SHA, artifact digests, manifests, and independent results for inspection.

C.2 does not qualify runtime execution. C.3 does not execute the PE. C.4 does not qualify arbitrary external COM objects or all Direct3D behavior. No C.2–C.4 promotion occurs on workflow labels alone.
