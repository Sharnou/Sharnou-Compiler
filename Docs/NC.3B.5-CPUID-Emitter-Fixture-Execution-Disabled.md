# NC.3B.5 — CPUID Emitter Fixture and Byte-Level Qualification (Execution Disabled)

**Status:** IMPLEMENTATION CONTRACT / NOT IMPLEMENTED / NOT QUALIFIED  
**Parent:** NC.3B.4 request/result wire ABI v1  
**Required unwind prerequisite:** NC.3B.3F exact-head Windows acceptance PASS  
**Execution policy:** CPUID/XGETBV MUST NOT be executed in this milestone.

## 1. Objective

Implement a Sharnou-owned AMD64 instruction-encoding fixture for the future CPUID adapter, then independently verify its bytes and register-state contract without mapping or invoking the fixture as executable code.

This milestone proves only that the compiler can construct and validate the intended instruction sequence. It does not create a callable API, link the fixture into an executable PE code section, execute a processor query, or authorize a hardware experiment.

The fixture is a data artifact:
- `cpuid-emitter-fixture.bin` — exact emitted instruction/template bytes.
- `cpuid-emitter-fixture.json` — decoded operation map, expected register/data flow, wire-ABI bindings, source/test hashes, and execution-disabled attestation.

The binary is stored as a sidecar or ordinary non-executable data. It is not placed in `.text`, exported, registered as a function, passed to `CreateThread`, or mapped with executable protection.

## 2. Dependency gates

NC.3B.5 must stop unless all are true:
1. NC.3B.3F reports `PASS_UNWIND_QUALIFIED` for the exact ancestor head.
2. NC.3B.4 wire ABI v1 is frozen and its synthetic backend passes exact-head Windows host-buffer tests.
3. The tested two-String Win64 ABI maps request pointer/length to RCX/RDX and response pointer/length to R8/R9.
4. The flags-zero/full-function-push unwind profile remains accepted for any later nonleaf adapter.
5. No unresolved import, DLL, register-preservation, or source-provenance discrepancy exists.

The NC.3B.4 synthetic backend must return fixed patterns only. It must not contain the CPUID opcode in a reachable code path.

## 3. Emitter fixture format

### 3.1 Instruction identity

The one-instruction CPUID encoding fixture uses the architectural opcode bytes `0F A2`. It is recorded as data and has an exact expected byte count of two for the CPUID instruction itself. Any surrounding template bytes must be separately identified in the operation map and have independently checked instruction boundaries.

XGETBV is not part of this fixture. Its encoding, gating and execution policy require a separate milestone and explicit decision.

### 3.2 Intended adapter data flow (static contract only)

The eventual adapter sequence is designed to:
1. Read the exact 8-byte request into private temporaries.
2. Arrange the input leaf in EAX and subleaf in ECX.
3. Execute the CPUID instruction only in a later, separately authorized runtime milestone.
4. Capture all four output register values, including EBX, before restoring caller state.
5. Serialize EAX/EBX/ECX/EDX to the exact 16-byte response only after the operation is complete.
6. Return the separate int32 status.

NC.3B.5 does not emit a callable adapter. The static fixture may include annotated template encodings for the surrounding operations, but it must not package them into a callable PE function or place them in an executable section.

### 3.3 RBX preservation invariant

The Windows x64 ABI treats RBX as nonvolatile. The future adapter must preserve the caller's RBX while retaining CPUID's EBX result.

The fixture's operation map must therefore distinguish:
- save caller RBX;
- execute/represent the CPUID operation;
- capture the CPUID EBX output into private result storage;
- restore caller RBX.

The verifier must reject an operation ordering that restores RBX before the EBX result is captured. It must also reject any sequence that clobbers a nonvolatile register without a corresponding full-function prologue save/restore strategy and unwind description.

A static byte fixture is not proof of runtime ABI preservation; that remains an explicit later runtime-test requirement.

## 4. Execution-disable controls

Every test and build path must assert:
- `runtime_invocations = 0`;
- fixture is data-only;
- no executable mapping is requested or created for the fixture;
- fixture bytes are absent from PE `.text`, `.pdata`, and `.xdata`;
- no new export references the fixture;
- no function pointer or entry point references it;
- no CPUID or XGETBV instruction is executed;
- no XGETBV bytes are emitted;
- no new DLL or OS API import is introduced.

The test harness may parse PE files, inspect the fixture, compare hashes, and inspect section characteristics. It must never load or call the fixture bytes.

## 5. Independent verification

The byte verifier must be independent of the emitter's serialization routine. It must:
1. Parse the sidecar using checked file bounds.
2. Decode the CPUID instruction identity from bytes and verify its instruction boundary.
3. Compare the operation map with the raw fixture bytes.
4. Validate register input/output annotations and EBX capture-before-RBX-restore ordering.
5. Verify the 8-byte request and 16-byte response field offsets and unsigned widths against the frozen NC.3B.4 schema.
6. Verify no XGETBV operation exists.
7. Verify fixture hash and exact source/wire-ABI heads.
8. Verify the fixture is not referenced by any executable PE section, export, or runtime entry.
9. Reject mutated/truncated/extra-byte fixture variants.
10. Emit a machine-readable report pinned to the exact source, schema, test and workflow commits.

## 6. Required qualification tests

Minimum 30 uniquely named positive and negative assertions, zero skips:
- exact CPUID opcode bytes and instruction length;
- operation-map offset and byte-hash agreement;
- request EAX and subleaf ECX field mapping;
- output field ordering EAX/EBX/ECX/EDX;
- high-bit EBX/EAX synthetic values represented as unsigned 32-bit patterns;
- EBX capture-before-RBX-restore static-order checks;
- reject missing RBX save;
- reject early RBX restore;
- reject omitted EBX capture;
- reject nonvolatile clobber without restore declaration;
- reject wrong CPUID opcode, truncated opcode, trailing bytes, wrong length and wrong operation offset;
- reject any XGETBV operation;
- reject fixture stored in executable PE section;
- reject PE exports/entry points/function tables referencing fixture bytes;
- reject any runtime invocation counter other than zero;
- reject any new import or DLL dependency;
- reject stale source/test/schema hashes;
- repeated emission must yield identical fixture bytes and stable manifest fields for identical input.

Negative fixtures are parse-only and must never be executed.

## 7. Required outputs

- CPUID byte-fixture sidecar and decoded operation map.
- Input wire-ABI schema digest and accepted NC.3B.4 source commit.
- Fixture manifest and independent verifier report.
- Exact-head Windows evidence with positive/negative test counts and zero execution count.
- PE section/import/export comparison report.
- SHA-256 for every source, test, schema, PE control and generated sidecar.
- A single deterministic evidence ZIP, plus a separate archive SHA-256 sidecar.

## 8. Explicit nonclaims and authorization boundary

NC.3B.5 does not prove processor support, CPUID leaf availability, actual hardware output, or runtime RBX restoration. It does not authorize a CPUID call, does not authorize XGETBV, and does not establish an OS feature policy.

Only after NC.3B.5 exact-head qualification passes may NC.3B.6 conduct a final GO/NO-GO review. Even a GO decision will not itself execute CPUID. A separate user authorization is required before any later runtime experiment.

**Disposition:** execution-disabled emitter fixture contract only. No CPUID/XGETBV instruction is executed. Keep the milestone OPEN / DRAFT / UNMERGED until implementation and exact-head Windows evidence exist.
