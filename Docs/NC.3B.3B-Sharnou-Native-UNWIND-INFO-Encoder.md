# NC.3B.3B — Sharnou-Native AMD64 UNWIND_INFO Encoder

**Status:** IMPLEMENTED / EXACT-HEAD WINDOWS ENCODER QUALIFICATION PASS / WINDOWS OS UNWIND NOT QUALIFIED  
**Parent:** NC.3B.3A per-function code ownership  
**Qualified NC.3B.3A prerequisite:** `f9c2872cac206e7cf5ff30b87aca3cada939552f`  
**Scope:** Encoder and deterministic metadata records only. Section emission is NC.3B.3C; independent parsing is NC.3B.3D.

## 1. Objective

Implement a Sharnou-owned version-1 AMD64 `UNWIND_INFO` encoder. Its input is the finalized, compiler-generated function/prologue operation ledger emitted by an accepted NC.3B.3A implementation. It must not infer unwind operations from arbitrary byte patterns or accept an incomplete manually authored record.

This document began as the implementation contract. Section 12 records the subsequently implemented compiler integration and exact-head Windows qualification.

## 2. Windows AMD64 version-1 binary contract

The encoder supports version 1 only, with flags zero for the initial milestone. Exception handlers, termination handlers, chained records, machine frames, XMM saves, and any unsupported operation are rejected until separately designed and qualified.

### 2.1 Header

Four bytes, little-endian bit packing:

| Byte | Bits | Field |
|---:|---|---|
| 0 | 0–2 | Version = 1 |
| 0 | 3–7 | Flags = 0 |
| 1 | 0–7 | SizeOfProlog |
| 2 | 0–7 | CountOfCodes (number of 16-bit slots, including operand slots) |
| 3 | 0–3 | FrameRegister |
| 3 | 4–7 | FrameOffset, scaled by 16 |

Version-1 prologue length and each code offset are one byte. Reject a prologue longer than 255 bytes and reject code offsets that cannot be represented. Frame register zero means no frame register; RBP is register code 5.

### 2.2 UNWIND_CODE slot

Each slot is a little-endian 16-bit word:

- low byte: CodeOffset, measured from function start to the byte immediately after the instruction that completes the unwind-visible operation;
- high byte low nibble: UnwindOp;
- high byte high nibble: OpInfo.

Slots are listed in descending CodeOffset order. Multi-slot operands immediately follow their primary operation slot and count toward CountOfCodes. The storage area is rounded to an even number of slots before any trailing optional payload. Flags=0 means there is no trailing handler/chained payload in this milestone.

### 2.3 Supported operation set

| Op | Name | Required encoding |
|---:|---|---|
| 0 | UWOP_PUSH_NONVOL | OpInfo is nonvolatile GPR register number; one slot |
| 1 | UWOP_ALLOC_LARGE | OpInfo 0 + one following 16-bit slot containing allocation/8; OpInfo 1 + two following slots containing unscaled 32-bit allocation |
| 2 | UWOP_ALLOC_SMALL | OpInfo = allocation/8 − 1; one slot; 8–128 bytes |
| 3 | UWOP_SET_FPREG | OpInfo must be zero; one slot |
| 4 | UWOP_SAVE_NONVOL | OpInfo is nonvolatile GPR number; next slot is stack offset/8 |
| 5 | UWOP_SAVE_NONVOL_FAR | OpInfo is nonvolatile GPR number; next two slots are unscaled 32-bit stack offset |

The encoder chooses the shortest valid stack-allocation representation. For the current compiler's minimum frame size (0x1110), `UWOP_ALLOC_LARGE` OpInfo 0 is expected. Frames above 512 KiB−8 use OpInfo 1 where the size fits the supported 32-bit form. All values must be range-checked before serialization.

GPR numbering follows the AMD64 unwind register map: RAX=0, RCX=1, RDX=2, RBX=3, RSP=4, RBP=5, RSI=6, RDI=7, R8–R15=8–15. Only nonvolatile registers may appear in PUSH_NONVOL/SAVE_NONVOL operations.

## 3. Current Sharnou prologue encoding

The current source emits the core prologue sequence:

1. PUSH RBP — one byte; encode UWOP_PUSH_NONVOL for RBP, CodeOffset 1.
2. Zero or more compiler-planned nonvolatile GPR pushes (RBX, RSI, RDI, R12–R15). Emit one UWOP_PUSH_NONVOL per actual push, each with its instruction-end CodeOffset. These pushes precede allocation and remain saved for the full function lifetime.
3. A page-probe loop using volatile RAX/R10 and memory touches. It changes no unwind-visible nonvolatile register or RSP value; it requires no separate unwind opcode.
4. SUB RSP,SubAllocationBytes — CodeOffset is the byte offset immediately after the SUB instruction. Encode only this subtraction with the shortest valid ALLOC opcode; do not include bytes already represented by PUSH_NONVOL operations.
5. LEA RBP,[RSP+0xF0] — encode UWOP_SET_FPREG with FrameRegister RBP and FrameOffset nibble 15. CodeOffset is the instruction-end offset after this LEA.

FrameRegister=RBP (5), FrameOffset=15, and FramePointerOffsetBytes=0xF0. The frame pointer is established after stack allocation. SubAllocationBytes covers the local frame; PushedNonvolatileBytes covers RBP plus any extra saved GPR pushes. TotalStackDeltaBytes = PushedNonvolatileBytes + SubAllocationBytes. SubAllocationBytes is selected so the final body RSP is 16-byte aligned after those pushes, and it is at least 0xF0+1 byte (the current source minimum is substantially larger). The probe loop runs after the pushes and probes exactly SubAllocationBytes from the then-current RSP.

Local slots are addressed relative to RBP at RSP+0xF0. Their signed displacement is SlotPosition-0xF0 and may be negative or positive; the compiler's frame-address emitter and verifier must accept both signed disp32 forms. The epilogue LEA displacement is SubAllocationBytes-0xF0, after which the saved nonvolatile registers are popped in reverse order.

The complete prologue byte length includes the nonvolatile pushes, page-probe instructions, SUB adjustment, LEA frame-register establishment, and subsequent parameter-home stores classified as prologue code. It must remain <=255 bytes. Prologue operations must be emitted with instruction-boundary offsets; do not guess lengths from source syntax.

The expected operation list is in descending CodeOffset order: SET_FPREG (last prologue operation), ALLOC for SubAllocationBytes, extra saved-register PUSH_NONVOL operations in reverse execution order, then saved RBP. The frame-register field is 5 and the scaled FrameOffset nibble is 15.

## 4. Nonvolatile saves and body-state constraints

NC.3B.3A must complete the whole-function nonvolatile state inventory first.

- The historical NC.3B.2 `sh_abi_test_rbx_clobber` saves/clobbers/restores RBX in the function body. It is a normal-return preservation fixture, not evidence that this body interval is described by prologue unwind codes.
- The current StringEqual and MemoryFill lowering also writes RSI/RDI in the body after saving them in frame slots, then reloads them.
- Do not emit an unwind record that claims every body PC has the same saved-register state if the emitted code changes that state only within a body interval.

The initial v1 profile does not admit body-only nonvolatile save intervals or split/chained records. NC.3B.3A must move the save into the function prologue for the full function lifetime or remove the nonvolatile clobber. If neither is possible, stop this chain and design a separately reviewed CHAININFO extension before implementation. The encoder rejects Flags!=0 and any ambiguous state interval.

For a future production CPUID adapter, RBX output capture-before-restore is a later NC.3B.5/3B.6 requirement. Do not silently reinterpret the NC.3B.2 test intrinsic as proof of that sequence.

## 5. Encoder algorithm and invariants

1. Accept only a schema-valid finalized function ledger with unique function IDs and operation IDs.
2. Validate each operation against an admitted prologue instruction, instruction-end offset, register class, and stack-slot location.
3. Let n be the number of extra saved nonvolatile GPRs excluding RBP. Validate PushedNonvolatileBytes = 8*(1+n), SubAllocationBytes = AlignUp(RequiredLocalBytes + 8*n,16) - 8*n, and TotalStackDeltaBytes = PushedNonvolatileBytes + SubAllocationBytes. Compare ALLOC to the exact emitted SUB immediate.
4. Validate CodeOffset <= SizeOfProlog <= 255.
5. Sort unwind operations by descending CodeOffset using a stable deterministic tie-breaker for equal offsets; reject ambiguous same-offset operations unless the instruction semantics explicitly support them.
6. Expand each operation to its primary slot and required operand slots, preserving little-endian operand order.
7. Calculate CountOfCodes from all slots, reject >255, and add zero padding when needed to make the slot count even.
8. Calculate serialized record size with checked arithmetic; align each record to DWORD for future .xdata placement.
9. Emit exact bytes plus a decoded audit record and source-ledger digest.
10. Re-parse the encoded bytes with an encoder-independent test decoder. A round trip through the same encode helper is not an independent test.
11. Fail closed on unsupported flags, versions, opcodes, register classes, malformed operands, offset overflow, or unowned instructions.

## 6. Minimum tests

- Golden headers: Version/Flags, SizeOfProlog boundaries 0/1/255, frame register/offset packing.
- PUSH_NONVOL for RBP and RBX; reject volatile register codes and RSP.
- SET_FPREG zero OpInfo; reject nonzero OpInfo or missing frame register.
- ALLOC_SMALL sizes 8/128; reject 0/7/129 and nonmultiples of 8.
- ALLOC_LARGE OpInfo 0 at lower/upper representable boundaries.
- ALLOC_LARGE OpInfo 1 with nontrivial high and low 16-bit parts; reject truncated/overflowed operand and reserved OpInfo.
- SAVE_NONVOL and SAVE_NONVOL_FAR with RBX/RSI/RDI; reject volatile registers, bad scaling, and out-of-frame save locations.
- Descending CodeOffset ordering and duplicate-offset policy.
- Even-slot padding, DWORD record alignment, count accounting.
- Prologue length 255 accepted and 256 rejected.
- Round-trip decoder parity, deterministic repeated output, stable hashes.
- Reject body clobber intervals not represented by the state ledger.

Minimum: 24 uniquely named golden/negative assertions, zero skipped. Tests must report raw expected/actual bytes and case IDs.

## 7. Handoff to NC.3B.3C

NC.3B.3B produces deterministic `UNWIND_INFO` byte records and relocation-independent function metadata. NC.3B.3C consumes these records to place them in DWORD-aligned `.xdata`, emit image-relative `RUNTIME_FUNCTION` records in sorted `.pdata`, and set Exception Directory index 3.

The encoder must not calculate final PE RVAs. The linker assigns those only after final function and section layout.

## 8. Constraints

- No CPUID/XGETBV byte emission or execution.
- No compiler import-table change.
- No third-party assembler, linker, compiler, source, or package.
- No Windows system DLL copy, bundle, rename, replacement, or disguise.
- Do not modify the frozen Stage 7A/R2.6/R2.7 evidence.
- Keep the target open/draft until source changes and exact-head Windows evidence exist.

## 9. Normative references

- Microsoft x64 exception handling: https://learn.microsoft.com/en-us/cpp/build/exception-handling-x64
- Microsoft x64 prolog and epilog: https://learn.microsoft.com/en-us/cpp/build/prolog-and-epilog
- Microsoft x64 calling convention and unwindability: https://learn.microsoft.com/en-us/cpp/build/x64-calling-convention

**Historical disposition before source implementation:** encoder contract generated only; no encoder code or milestone completion was then claimed. See Section 12 for the current implementation and qualification record.


## 10. Clarification: full-function saved-register pushes are the v1 policy

NC.3B.3A has now frozen the initial v1 policy: no body-only nonvolatile save phase and no CHAININFO/split range in this target.

For a function that needs RSI, RDI, RBX, or another nonvolatile GPR, the accepted design:
1. Determines the clobber set before code emission.
2. Emits PUSH RBP, then each required additional PUSH_NONVOL, before the local stack allocation and before LEA establishes RBP.
3. Records one UWOP_PUSH_NONVOL per actual push with its instruction-end CodeOffset.
4. Computes SubAllocationBytes from required local bytes and push-count parity so the resulting body RSP is 16-byte aligned.
5. Encodes only SubAllocationBytes with ALLOC_SMALL/ALLOC_LARGE; the separate PUSH_NONVOL operations account for the pushed registers.
6. Uses an epilogue LEA RSP, negative-push-bytes[RBP], followed by POPs in reverse push order, POP RBP, RET.

The allocation unwind operation describes only the SUB RSP amount. It must not double-count the separate push operations. The total frame extent used by local slot displacement calculation is the sum of pushed nonvolatile bytes and the SUB allocation.

The current function with the historical 0x36A0 frame and no extra saved GPRs keeps SubAllocationBytes=0x36A0. With one extra saved GPR, SubAllocationBytes must use the 8-mod-16 residue needed to preserve call-site alignment after the additional push; the required local bytes must still fit. Update NC.3B.1 frame/probe tests to verify the exact target for the actual SUB amount after all pushes, the frame-pointer anchor, and final call-site alignment.

No body-state phases or chained records are admitted in the initial v1 profile. If any cannot be converted to whole-function prologue saves or volatile-register-only lowering, this target is BLOCKED and requires a separately designed extension.


## 11. Frame and stack-probe binding

The encoder input must distinguish:
- n: number of extra saved nonvolatile GPRs, excluding mandatory RBP.
- PushedNonvolatileBytes = 8*(1+n), including PUSH RBP.
- RequiredLocalBytes: greatest local/scratch slot extent relative to the post-allocation RSP.
- SubAllocationBytes = AlignUp(RequiredLocalBytes + 8*n,16) - 8*n.
- TotalStackDeltaBytes = PushedNonvolatileBytes + SubAllocationBytes.
- FrameRegister=RBP (5), FrameOffset nibble=15, FramePointerOffsetBytes=0xF0.
- The final frame pointer is RBP=body RSP+0xF0; local slot disp32 is SlotPosition-0xF0.

The unwind record contains PUSH_NONVOL for saved RBP and every additional saved nonvolatile register, ALLOC for SubAllocationBytes only, and SET_FPREG for the final LEA RBP,[RSP+0xF0]. The encoder must reject any mismatch between the formula, emitted SUB immediate, and decoded prologue.

The NC.3B.1 regression must prove the probe loop touches the exact SubAllocationBytes target after all pushes, verifies the LEA frame-pointer anchor, covers RequiredLocalBytes, and reaches a 16-byte-aligned body RSP. The historical 0x36A0 no-extra-push fixture remains an unchanged control.


## 12. Source implementation and exact-head Windows qualification

**Implementation status:** the deterministic flags-zero AMD64 encoder is implemented and integrated into the compiler's output path on this branch. The encoder consumes the finalized NC.3B.3A ownership sidecar only after the independent NC.3B.3A PE/code-range verifier passes against the same exact source head and linked `.text` bytes.

### 12.1 Implemented source files

- `Stage0/NC3B3BUnwindEncoder.ps1` — encoder library and compiler sidecar generator.
- `Stage0/SharnouCompiler.ps1` — invokes the independent ownership verifier, then the encoder; cleans up all generated outputs if either stage rejects the candidate.
- `Tools/NC3B3BUnwindInfoVerify.ps1` — separate byte-level decoder and manifest verifier.
- `Tests/Test-NC3B3BUnwindEncoder.ps1` — golden-byte, negative, schema-shape, DLL and executable integration assertions.
- `Schemas/NC3B/AMD64-Unwind-Operation-Ledger-v1.schema.json` — operation input contract, including the allocation operand.
- `Schemas/NC3B/UNWIND-INFO-Encoding-Manifest-v1.schema.json` — emitted sidecar manifest contract.
- `.github/workflows/nc3b3b-unwind-encoder.yml` — exact-head Windows qualification and inherited regression matrix.

For each generated PE, the compiler emits two adjacent sidecars: `.unwindinfo.bin` containing DWORD-aligned Version-1/Flags-0 records, and `.unwindinfo.json` containing source and text digests, per-function offsets, decoded operation records, record hex, and hashes. The PE image itself is not rewritten by NC.3B.3B.

### 12.2 Exact-head Windows evidence

**Canonical PR workflow:** [Run #18 — 47433704490](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47433704490)  
**Exact source head:** `4a607ab7e15edc8c54b6cd34e6ce84691311a193`  
**Event:** `pull_request`  
**Conclusion:** `success`; all 20 job and post-job steps completed successfully, with no failed or skipped workflow steps. The final docs-bearing head was rerun after the implementation record was added.

Encoder qualification:
- **54 passed, 0 failed** in the NC.3B.3B encoder suite.
- DLL integration: four function records, 52 sidecar bytes; independent verifier PASS.
- EXE integration: one compiler entry record, 12 sidecar bytes; independent verifier PASS.
- Both fixtures retained a zero PE Exception Directory index 3; the encoder made no `.pdata` or `.xdata` section changes.
- Golden encodings cover the frame header and ordering, PUSH_NONVOL, SET_FPREG, ALLOC_SMALL, ALLOC_LARGE opinfo 0/1, SAVE_NONVOL, SAVE_NONVOL_FAR, odd-slot padding, and DWORD alignment.
- Negative cases cover volatile/RSP register rejection, allocation bounds/alignment/overflow, unsupported operations, duplicate/out-of-range CodeOffsets, oversized prologues, and invalid frame-register/offset configuration.
- The independent decoder verified emitted DLL and EXE records and their manifest representations.

Inherited frozen regression matrix, all passing on that same exact PR head:

| Suite | Result |
|---|---:|
| NC.3B.3A function ownership/prologue/epilogue | 57 passed / 0 failed / 0 skipped |
| NC.3A contract | 62 / 62 |
| R2.6 | 170 / 170 |
| R2.7.1–R2.7.10 | 158 / 158 |
| Stage 7A | 23 / 23 |
| NC.3B.1 stack probe | 4 / 4 |
| NC.3B.2 RBX ABI and caller sentinel | 12 / 12 |
| PE32+ DLL export profile | 26 / 26 |
| Native DLL host invocation | 33 / 33 |
| Win64 string pointer/length ABI | 11 / 11 |

**Artifact:** `nc3b3b-unwind-encoder-47433704490-attempt-1`  
Artifact ID: `15894177011` · Size: `137,335` bytes · SHA-256: `2c995a4fda3f8cc046bbde2a09716ee585ccb985d234d030472b2b6df85aaa4c`.

### 12.3 Disposition and strict scope boundary

**NC.3B.3B encoder implementation and exact-head Windows qualification: PASS** at `4a607ab7e15edc8c54b6cd34e6ce84691311a193`. This is an encoder/sidecar qualification, not a Windows OS unwind qualification and not a PE exception-directory integration.

- No `.pdata` or `.xdata` is emitted.
- PE Optional Header Exception Directory index 3 remains zero and is asserted by the tests.
- No final image RVAs are assigned to the records.
- No `RtlLookupFunctionEntry` or `RtlVirtualUnwind` test of Sharnou-generated static metadata has been run.
- No change to the executable import table is authorized.
- No CPUID or XGETBV instruction is emitted or executed.
- PR #160 remains OPEN / DRAFT / UNMERGED pending source review.

The next implementation milestone is NC.3B.3C: consume these deterministic sidecars only after final PE function layout, assign final RVAs, append `.xdata` and sorted image-relative `.pdata`, set Exception Directory index 3, and independently verify that the pre-existing import/export/relocation layout remains intact.
