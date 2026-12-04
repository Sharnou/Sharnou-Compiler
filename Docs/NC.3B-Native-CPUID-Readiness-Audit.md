# NC.3B — Native CPUID Primitive Readiness Audit

**Audit date:** 2026-12-04 (Africa/Cairo)  
**Status:** `NO_GO_FOR_CPUID_EXECUTION`  
**Tracking:** [Issue #151](https://github.com/Sharnou/Sharnou-Compiler/issues/151)  
**Parent design:** [Issue #149](https://github.com/Sharnou/Sharnou-Compiler/issues/149)  
**Starting HEAD:** `75b3e84c7780c383a3ebead2ee20fb805df1b4b0` on `nc3a/processor-contract-validation`  
**Audit branch:** `nc3b/readiness-audit`  
**PR #128:** OPEN / DRAFT / UNMERGED, head `5438dab18ee7668595d1211842bc2e51820ad87f` (unchanged)  
**PR #150:** OPEN / DRAFT / UNMERGED, head `75b3e84c7780c383a3ebead2ee20fb805df1b4b0` (unchanged)

## 1. Executive decision

The Sharnou bootstrap has the basic ability to emit literal AMD64 machine-code bytes, construct PE32+ images, link calls through a fixed IAT, and run native Windows executables and DLL exports. Existing Windows tests provide good evidence for the current restricted runtime surface.

That is **not enough to authorize a CPUID implementation**.

Two concrete ABI blockers were found in the current source:
1. The generated stack frame is always larger than one page, but the prologue performs one direct `sub rsp, frameSize` without probing intervening pages.
2. No CPUID-capable path has been tested for preserving the nonvolatile RBX register after CPUID overwrites EBX.

A third required decision is unresolved: how the four uint32 register values are delivered without truncating or sign-converting them. Current Sharnou source-language values are signed 32-bit Integer and String(pointer+byte-length); there is no declared four-register/uint32 aggregate type or owned writable byte-buffer API.

**Decision: CPUID instruction emission and execution remain NOT AUTHORIZED.** Do not add `0F A2` to the compiler, introduce a CPUID builtin, or execute CPUID from a Sharnou-produced executable until the readiness gates in Section 8 pass.

This is a bounded engineering decision, not a claim that the whole compiler is unusable. Existing supported runtime operations and their recorded tests remain valid within their proven scope.

## 2. Scope and exact sources reviewed

All files were read from the NC.3A branch before creating this audit branch.

| Source | Reviewed identity | Role |
|---|---|---|
| `Stage0/SharnouCompiler.ps1` | blob `6f46c49d32a7d08cc1450db62671bafa378fc764` | Stage 0 lexer/parser, AMD64 byte emission, prologue, PE linker |
| `Tools/SharnouPEVerify.ps1` | blob `cc8164ccb128c893f5fae74a22d595b553b18aaa` | PE32+ import/section/relocation/export verifier |
| `Tests/Test-Stage7A.ps1` | read from parent head `5438dab...` | compile/run/negative/control-flow regression |
| `Tests/Test-PeDllExports.ps1` | parent head `5438dab...` | DLL export writer and malformed-image tests |
| `Tests/Test-PeDllHostInvocation.ps1` | parent head `5438dab...` | PowerShell host calling actual native DLL exports |
| `Tests/Test-StringPointerLengthAbi.ps1` | blob `2493ace307478e5bdbef105caf002d1b021253ae` | Internal Win64 and four-slot pointer/length ABI |
| `.github/workflows/stage7a-control-flow.yml` | blob `5f40aa25a7b67ce279e2d7c4160506ade3e5703a` | Windows compiler build/run suite |
| `.github/workflows/pe-dll-export-profile.yml` | blob `d19d9b6e263ec69d3262ed69d655e5b2e13cf840` | Windows DLL/export/host/ABI suite |

No external source files, code or datasets were copied. No C++, C++ wrapper, CMake file or third-party program was introduced.

## 3. Capability findings

### 3.1 Native instruction-emission capability — PARTIAL / CPUID UNQUALIFIED

The bootstrap uses a byte-list emitter:
- `Emit-Bytes` appends caller-supplied byte sequences to `.text`.
- `Emit-I32` writes checked signed 32-bit immediates/displacements.
- Existing emitters hand-encode integer arithmetic, comparisons, conditional branches, calls, memory operations and string/span helpers.
- The linker resolves Data, IAT, Code and Call fixups and rejects unresolved targets or out-of-range rel32 displacements.

This is sufficient as an underlying mechanism to add a fixed CPUID byte sequence, but it is **not a general instruction encoder**. No instruction abstraction, CPUID/XGETBV emitter, CPUID-specific instruction-byte check or runtime test exists in the current source.

The current compiler source contains no CPUID or XGETBV implementation. In particular:
- no CPUID instruction sequence;
- no exact EAX/ECX input preservation test;
- no atomic four-register output capture;
- no nonzero-subleaf test;
- no CPUID feature/OS-state distinction at runtime.

**Disposition:** emission mechanism exists; CPUID capability remains unimplemented and unqualified.

### 3.2 Windows x64 ABI — PARTIAL; BLOCKED FOR CPUID

Existing code and tests provide evidence for:
- four integer/pointer argument registers RCX, RDX, R8 and R9;
- the project's internal String representation as a 64-bit pointer plus 32-bit byte length occupying two register slots;
- 32-byte home/shadow space in existing generated calls;
- 16-byte stack alignment in ordinary generated call paths;
- native DLL exports loaded and invoked by a 64-bit PowerShell 5.1 host;
- repeated and concurrent calls through the existing restricted four-slot pointer/length export interface.

These results do **not** prove the complete Windows x64 ABI. In particular, they do not verify RBX preservation under a CPUID instruction, exception unwinding, or a large-frame stack probe.

#### Blocker A — RBX nonvolatile preservation — FIXED FOR THE SAVE/RESTORE MECHANISM; CPUID OUTPUT ORDER NOT YET QUALIFIED

The CPUID instruction writes EAX, EBX, ECX and EDX. On Windows x64, RBX is nonvolatile and any callee that uses it must restore the caller's value. Microsoft's ABI register table identifies RBX as nonvolatile. citeturn403534search0turn403534search3

**NC.3B.2 implementation:** Stage0 now contains explicit RBP-relative RBX store/load emitters and an opt-in internal ABI test intrinsic. Without `-EnableInternalAbiTestIntrinsics`, the intrinsic is not registered and test source is rejected with a source-located diagnostic. The qualified sequence stores RBX to a frame slot, clobbers RBX with a distinct 64-bit value, and reloads RBX from the same slot before returning.

**Native caller-sentinel proof:** a generated Sharnou DLL was loaded and invoked from a 64-bit PowerShell 5.1 host. A separate raw AMD64 caller thunk installed sentinel `0xA1B2C3D4E5F60718`, invoked the exported Sharnou function, then observed that exact sentinel in RBX after return. The thunk itself was registered with a dynamic runtime-function table so the test wrapper had its own unwind description. The DLL test itself remained in the current no-import PE export profile.

Exact source/test/workflow head `60dfda74a9efc0dec565a9ccf9f28a1e1d048b6e`:
- [Compiler and full regression run 47357551459](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47357551459), job `145126013755`: NC.3A 62/62, R2.6 170/170, R2.7.1–R2.7.10 158/158, Stage 7A 23/23, NC.3B.1 4/4, NC.3B.2 12/12; R2.7.10 exact-head binding passed for 124 tracked inputs.
- [DLL/host/ABI run 47357551404](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47357551404), job `145126013892`: DLL profile 26/26, host invocation 33/33, String ABI 11/11, Stage 7A 23/23, NC.3B.1 4/4 and NC.3B.2 12/12.

**Qualification boundary:** this proves the save/clobber/restore mechanism and a normal-return host sentinel. It does not execute CPUID, verify that the actual CPUID EBX output is copied into the result record before caller RBX is restored, or qualify exception unwinding through the generated Sharnou function. The dynamic unwind record belongs only to the test caller thunk; Sharnou's generated DLL still has no qualified static `.pdata`/`.xdata` data.

**Disposition:** `NC.3B.2 = WINDOWS_CI_PASS_RBX_PRESERVATION_FIXTURE_ONLY`. The RBX save/restore emitter/caller-preservation primitive is qualified for the tested normal-return path. The eventual CPUID operation's capture-before-restore ordering remains part of NC.3B.5/3B.6; overall CPUID remains unauthorized.

#### Blocker B — stack allocation crossed the page-probe threshold — FIXED / WINDOWS CI PASS

The original source used one direct stack subtraction while the Set-FrameSize formula guaranteed a minimum frame of 0x1110 (4,368 bytes), above the Windows page-probe threshold.

**Repair:** Stage0/SharnouCompiler.ps1 now emits a Sharnou-owned Emit-StackProbe path for every frame allocation >= 0x1000. It stores the exact target address in volatile R10, walks down in 0x1000-byte steps with volatile RAX, touches each intermediate page, touches the exact final target, and only then subtracts the frame size from RSP. Frames smaller than one page retain a direct subtraction. There is no __chkstk, CRT, or external helper call/import.

**Windows evidence:** a 300-local fixture produced a 0x36A0 frame. The native Sharnou executable passed PE verification and ran with output 300. A separate test validated the page-step, address compare/branch, page touches, final target touch, and exact equality between probed and allocated frame sizes.

- Combined compiler/R2.6/R2.7/stack-probe run [47352333507](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47352333507), job 145107728603, exact code/test/workflow head 1d18c5110fa23061510c86f928b3da0a9d985256: Stage 7A 23/23; R2.6 170/170; R2.7.1–R2.7.10 158/158; NC.3B.1 step succeeded; R2.7.10 evidence binding passed for 124 tracked inputs.
- DLL/host/ABI/stack-probe run [47352333682](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47352333682), job 145107729030, same exact head: DLL profile 26/26; DLL host invocation 33/33; String pointer/length ABI 11/11; Stage 7A 23/23; stack-probe 4/4.
- Isolated NC.3B.1 run [47352234261](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47352234261), job 145107387280: 4/4; frame size 0x36A0; executable SHA-256 903C45CDF3A0BFE11F09B9D9EB0C34684F01610CAB00FF293C1CA571211D743F.

The original frozen Tests/Test-Stage7A.ps1 was restored unchanged (blob 80d8df1c9a6da7c8fb6f2b414c2929f07ba44804) and continues to report 23/23. Stack-probe cases are run separately; they do not change the frozen Stage 7A count or R2.7 pinned source records. An earlier attempt expanded the frozen Stage 7A suite and correctly failed R2.7.10 exact-count binding; that change was reverted.

**Qualification boundary:** the measured native frame is 0x36A0. The tests demonstrate native growth for that multi-page frame and inspect the emitted page-probe loop. Exact 0x1000 and 0x1001 frame boundaries, alternate page-size environments, and general exception unwinding have not been separately qualified. The separate .pdata/.xdata unwind blocker remains open.

**Disposition:** NC.3B.1 = WINDOWS_CI_PASS_PAGE_PROBE_AND_LARGE_FRAME. This stack-probe blocker is closed within the stated test boundary; RBX preservation, unwind policy and result-buffer ABI remain open.

#### Blocker C — PE unwind metadata absent / OS unwinder not qualified — DESIGN REVIEW COMPLETE, IMPLEMENTATION OPEN

The current PE writer emits four sections for EXE (.text, .rdata, .idata, .reloc) and five for the restricted DLL profile (plus .edata). It does not generate .pdata/.xdata, leaves the PE Exception Directory (data-directory index 3, optional-header offsets +136/+140) zero, and the current verifier enforces the old 4/5-section shape without parsing a runtime-function table. No Windows test has used RtlLookupFunctionEntry/RtlVirtualUnwind against a Sharnou-generated nonleaf function.

Microsoft's current x64 exception-handling documentation states that a runtime-function table entry is required for functions that allocate stack or call another function; the table is placed in .pdata, with function unwind information in .xdata. The RUNTIME_FUNCTION entries are image-relative and sorted. UNWIND_INFO records the prologue effects and nonvolatile-register save locations. citeturn514491view0turn342653search1

**NC.3B.3 design review:** report Docs/NC.3B.3-Win64-Unwind-Metadata-Readiness-Design.md. The current prologue is a plausible encodable shape:
- PUSH RBP: UWOP_PUSH_NONVOL, RBP register code 5, code offset 1.
- MOV RBP,RSP: UWOP_SET_FPREG, RBP frame register code 5, frame offset zero (RBP is established when it equals RSP, before the fixed allocation).
- the page-probe loop uses volatile RAX/R10 and does not modify RSP; its volatile moves/touches have no nonvolatile unwind records.
- final SUB RSP,FrameSize: UWOP_ALLOC_LARGE, using info 0 with size/8 for allocations up to 512K-8, or info 1 with the unscaled 32-bit size above that.

The 4-bit FrameOffset field is scaled by 16 and ranges 0–240; this does not itself block the current prologue because RBP is set before SUB RSP with a zero offset. The fixed allocation is then separately represented by UWOP_ALLOC_LARGE. This is an encoding design inference, not verified by an OS unwind test. Any RBX save needed by the real CPUID adapter must be included in its prologue as UWOP_SAVE_NONVOL / UWOP_SAVE_NONVOL_FAR (or use validated chained unwind ranges); the current B.2 test-only RBX save happens in the body and is not unwind-described.

A separate code-layout blocker was found: DynamicLibrary arithmetic/builtin failures jump to one shared __runtime_fail tail, whose epilogue consumes whichever function's RBP frame is active. One RUNTIME_FUNCTION record cannot describe that same shared code address with multiple caller-specific function ranges/frame sizes. The B.3 implementation should emit per-function failure epilogues within each function's code range or use rigorously validated non-overlapping split ranges/chained unwind information.

**Disposition:** NC.3B.3 = DESIGN_REVIEW_COMPLETE / IMPLEMENTATION_NOT_STARTED / NOT_WINDOWS_QUALIFIED. The next implementation must add .pdata/.xdata, Exception Directory emission, complete non-overlapping function ranges, per-function error epilogues, verifier/mutant coverage, and native OS lookup/unwind tests. Do not treat this static design review as closing the unwind blocker.

### 3.3 Four-register result representation — DESIGN DECISION REQUIRED

The NC.3 contract requires EAX, EBX, ECX and EDX as one atomic result. Current source-level type support is signed 32-bit Integer and String(pointer+byte-length); the compiler has no uint32, uint64 or record/tuple return type and no general owned mutable byte-buffer constructor.

This is not necessarily a reason to add a new general-purpose type system before the first primitive. The existing two-String native export ABI provides a possible bounded wire contract:
- request buffer: 8 bytes, little-endian `leaf_eax` then `subleaf_ecx`;
- response buffer: 16 bytes, little-endian `EAX`, `EBX`, `ECX`, `EDX`;
- function return: a documented integer status, separate from the raw four-register record.

Two String arguments use the existing four Win64 GP slots (pointer/length for each buffer), so this can be prototyped at the DLL/host boundary without passing uint32 values through signed Integer. However, it requires:
- exact input/output length checks;
- non-null and address-range checks;
- a documented writable output-buffer ownership/lifetime rule;
- explicit little-endian byte layout;
- an atomic single-instruction result record;
- a host-created test buffer in CI and a Sharnou Engine-owned buffer API before product integration.

The current DLL verifier deliberately prohibits all OS imports in its EXPORTED-1 profile. That restriction is not an obstacle to a direct CPUID instruction, but it remains relevant to later processor-group APIs.

**Disposition:** possible minimal wire approach identified; not accepted/frozen as a public Sharnou API until the design records buffer lifetime, status values and bounds.

### 3.4 PE imports and Windows APIs — DIRECT CPUID: NO NEW IMPORT; TOPOLOGY: NOT READY

The CPUID instruction itself does not need a DLL import. A minimal leaf/subleaf primitive can therefore avoid changing the current EXE import table, provided it remains a direct machine instruction and does not call a helper API.

The current executable's imports are a fixed, manually emitted table. The PE verifier requires the current four DLLs and 25 named APIs; import descriptors, lookup tables, IAT offsets and import-by-name RVAs are generated in one coordinated linker block. The current DynamicLibrary verifier rejects all import/IAT directories and requires the DLL `.idata` payload to be all zeros.

Later NC.3 processor-group enumeration is different: group-aware APIs such as `GetActiveProcessorGroupCount`, `GetActiveProcessorCount`, `GetCurrentProcessorNumberEx`, `SetThreadGroupAffinity` and `GetThreadGroupAffinity` are Windows system APIs, not CPU instructions. They are not in the present IAT map or verifier allowlist.

**Disposition:**
- Direct CPUID emitter: no import-table change required.
- Processor-group enumeration/affinity: requires a separate import-table, ABI declaration, verifier and missing-API behavior milestone.
- Do not silently use a new import or assume dynamic `GetProcAddress` support in generated Sharnou programs.

### 3.5 Windows native test/qualification capability — EXISTS, BUT CURRENT WORKFLOWS DO NOT COVER NC.3B

Exact-head Windows results on the NC.3 parent commit `5438dab18ee7668595d1211842bc2e51820ad87f`:

| Workflow | Run / job | Result | What it proves |
|---|---|---:|---|
| Stage 7A | [47341721169](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47341721169) / `145070997889` | 23/23 | Native EXE compile, PE verify, execution, negative parser/type checks and selected opcode-presence checks |
| DLL export profile | [47341721205](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47341721205) / `145071247112` | 26/26 | Native PE32+ DLL writer, export table and hostile PE mutations, EXE control run |
| DLL host invocation | same DLL run | 33/33 | Real DLL load, exact named exports, four-slot pointer/length ABI, concurrent calls and guarded spans |
| Internal String ABI | same DLL run | 11/11 | Existing Win64 pointer/length parameter placements and 32-byte home-area behavior |

The DLL generated in that test run had SHA-256 `0455aaa4d42f8497c84fb52d1bf6b0ce972e14e7ccd66811b35090ad429f4bbf`.

These workflows do not include CPUID/XGETBV tests, RBX-preservation tests, large-frame guard-page probing, nonzero CPUID subleaf fidelity or four-register output verification.

The original Stage 7A and DLL workflows remain byte-identical because their identities are pinned by R2.7 cross-artifact checks. Separate NC3B-specific copies now trigger on `nc3b/readiness-audit`: `.github/workflows/nc3b-stage7a-control-flow.yml` and `.github/workflows/nc3b-pe-dll-export-profile.yml`; `.github/workflows/nc3b-stack-probe.yml` is the isolated stack-probe workflow. The exact-head combined Stage7A/R2.6/R2.7/stack-probe run 47352333507 and DLL/host/ABI/stack-probe run 47352333682 both passed. This closes the branch-CI trigger gap for the current readiness suite, not the CPUID-specific test gap.

**Disposition:** Windows native test infrastructure exists and is useful; CPUID-specific evidence does not exist.

## 4. REA, source and user-PC constraints

- No AOCL source was copied into this audit.
- AOCL SimNow mock data remains `QUARANTINED / NOT_ADMITTED`.
- REA must record the exact copyright holder, file-specific license, complete notices, attribution, redistribution conditions and provenance before any external code/data/documentation is copied, adapted or redistributed.
- NC.3B uses no external source. Any future AOCL source reuse must preserve each file's applicable BSD-3-Clause/MIT/NCSA notices and all conditions determined by the NC.2 audit.
- No Intel/AMD vendor contact.
- No C++, C++ wrappers, CMake, external compiler, assembler, linker, package, driver, CPU utility or third-party executable.
- **The only program permitted to be downloaded and installed on the user's PC is `Sharnou Engine.exe`.** GitHub CI may use only software already provisioned on its disposable runner; it must not install packages or bootstrap a toolchain.

## 5. Readiness matrix

| Capability | Evidence | Verdict |
|---|---|---|
| Literal AMD64 byte emission | `Emit-Bytes` and hand-coded emitters | PRESENT / STATIC REVIEWED |
| General AMD64 encoder | No general assembler/encoder found | NOT PRESENT |
| CPUID instruction | No CPUID emitter or instruction test | NOT IMPLEMENTED |
| Exact leaf/subleaf inputs | No native query interface/test | NOT QUALIFIED |
| Four-register atomic capture | No native tuple emitter/output contract | NOT QUALIFIED |
| RBX nonvolatile preservation | Gated RBX save/restore emitter; 12/12 Windows tests; caller observed sentinel 0xA1B2C3D4E5F60718 | WINDOWS CI PASS — NC.3B.2 FIXTURE ONLY |
| Existing Win64 4-slot ABI | Native DLL host tests 33/33 and String ABI 11/11 | PARTIALLY QUALIFIED |
| Large-frame stack probing | Sharnou-owned page stepping, exact target touch, native 0x36A0 frame; Windows run 47352333507 and isolated 47352234261 | WINDOWS CI PASS — NC.3B.1 |
| Windows x64 unwind information | NC.3B.3 design pinned RUNTIME_FUNCTION/.pdata/.xdata, UNWIND_INFO operations, and shared-error-tail issue; no implementation or OS test yet | DESIGN COMPLETE / IMPLEMENTATION BLOCKED |
| Direct CPUID imports | Instruction itself needs no import | NO CHANGE REQUIRED |
| Processor-group API imports | Not in current IAT/verifier set | NOT IMPLEMENTED |
| Native Windows test harness | EXE + DLL build/load/run suites exist | PRESENT |
| CPUID-specific Windows tests | None | NOT IMPLEMENTED |
| NC.3B branch workflows | Separate NC3B Stage7A, DLL/host/ABI and stack-probe workflows; exact-head runs 47352333507/33682 PASS | WINDOWS CI PASS FOR CURRENT REGRESSION SUITES |
| Four-register public API/writable buffer | Candidate wire format only; ownership unresolved | DESIGN REQUIRED |

## 6. Root-cause disposition and fixes

The readiness audit identified these engineering corrections before CPUID can be authorized:

1. **Stack probe — fixed and Windows-qualified (NC.3B.1).** The Sharnou-owned page-step/touch sequence is implemented; exact-head runs 47352333507 and 47354563013 pass the page-probe regression. See Sections 3.2 and 11. Do not use an external __chkstk/CRT helper. Exact threshold and alternate-page-size tests remain optional hardening, not the current critical blocker.
2. **RBX preservation — save/restore primitive passed; CPUID ordering still open.** NC.3B.2 qualified the compiler's frame save / intentional clobber / same-slot restore and the native caller sentinel. NC.3B.5/3B.6 must still prove CPUID writes EBX, Sharnou captures that value to the response record, and restores caller RBX before returning the status. No CPUID code has been emitted or run.
3. **Unwind policy — still open.** Determine whether the final CPUID adapter can be a true leaf under Windows x64 rules and whether the surrounding Sharnou caller can be unwound safely. Otherwise add .pdata/.xdata generation, Exception Directory validation and OS unwind tests. A true leaf has no stack allocation/call and does not modify any nonvolatile register at its observable boundaries; this needs exact instruction-level review and fault-path testing.
4. **Wire record — still open.** Freeze an 8-byte input / 16-byte output byte contract and separate status result, with exact length, bounds, non-null pointer, ownership and lifetime behavior. Never funnel arbitrary register bit patterns through signed Integer.
5. **Branch-specific CI — configured and Windows-qualified for the current non-CPUID readiness suite.** NC3B-specific copies preserve the original R2.7-pinned workflows. Current exact head 2e303b5f27ca2da9a527b2a68dd23fbf015bebc1 passed the NC.3A 62/62 suite, R2.6, R2.7, Stage 7A and the separate page-probe test. The separate DLL/host/ABI workflow passed on code/test head 1d18c5110fa23061510c86f928b3da0a9d985256. CPUID-specific tests still do not exist.
6. **Import-table discipline.** Keep the first CPUID instruction-only adapter free of OS imports. Processor-group APIs remain a separate import/linker/verifier milestone. Do not use undeclared GetProcAddress or silently expand the existing IAT.

Items 2–4 and CPUID-specific qualification remain prerequisites for a later CPUID execution authorization. Processor-group API imports are prerequisites for cross-logical-processor collection, not for a first current-processor CPUID primitive.

## 7. Preserved Reverse Engineering status

Nothing in NC.3B changes the architectural-source gates:
- E.3.6.5 source admission: BLOCKED.
- E.3.6.6 catalog authority: BLOCKED.
- E.3.6.7 corpus: `0 / NOT_FROZEN`.
- Decoder A/B: NOT AUTHORIZED under the normative milestone.
- DPRB against actual decoder exports: NOT RUN.
- E.3.6.11: NOT COMPLETE.

A processor CPUID profile is processor identification/capability observation, not a decoder specification and not proof of AMD64 instruction semantics.

## 8. NC.3B GO gates — all must pass before CPUID emission or execution

1. Freeze the binary request/result/status wire contract and Sharnou Engine-owned memory ownership interface.
2. COMPLETE — NC.3B.1 Sharnou-owned page probe, Windows native 0x36A0 large-frame execution and emitted-sequence verification.
3. COMPLETE FOR THE SAVE/RESTORE PRIMITIVE ONLY — NC.3B.2 emitted-byte check and native host caller-sentinel passed 12/12. Still required: CPUID EBX capture-before-restore ordering in B.5/B.6.
4. IMPLEMENT AND WINDOWS-QUALIFY NC.3B.3 .pdata/.xdata, Exception Directory, non-overlapping function ranges, per-function failure epilogues and OS unwind behavior.
5. Implement a CPUID-specific result adapter and tests for exact EAX/ECX leaf/subleaf inputs and atomic EAX/EBX/ECX/EDX output, including a nonzero subleaf.
6. Verify the generated PE import table; direct CPUID must not add unapproved imports.
7. PASS on current candidate head 2e303b5f27ca2da9a527b2a68dd23fbf015bebc1, Windows run [47354563013](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47354563013): NC.3A 62/62, R2.6 170/170, R2.7 158/158, Stage 7A 23/23 and NC.3B.1 stack probe. DLL/host/ABI regressions passed on preceding code/test head 1d18c5110fa23061510c86f928b3da0a9d985256.
8. PASS for currently configured branch-native regression workflows on their recorded exact heads. A future CPUID implementation must add exact-head CPUID tests and rerun them before GO.
9. User-PC installation boundary: only Sharnou Engine.exe is permitted. Confirm no external installation/download is required.
10. Verify no C++, C++ wrapper, CMake, AOCL build system or SimNow artifact enters the diff; REA review is mandatory for any prospective external source/data/docs.

Until every GO gate is proven, implementation_authorized=false.

## 9. Dependency-ordered next milestones

| Milestone | Target | Scope | Exit evidence |
|---|---|---|---|
| **NC.3B.1** | Win64 stack-probe correction | COMPLETE; Sharnou-owned page-by-page touching before SUB RSP | Windows 4/4 probe tests and native 0x36A0 frame run; exact evidence in Section 11 |
| **NC.3B.2** | RBX nonvolatile save/restore primitive | COMPLETE for the gated test fixture: save, deliberate clobber, same-slot restore, native caller sentinel | 12/12 on exact head 60dfda74a9efc0dec565a9ccf9f28a1e1d048b6e; runs 47357551459/47357551404 |
| **NC.3B.3** | PE unwind metadata and OS unwinder | DESIGN COMPLETE; add .pdata/.xdata, Exception Directory, per-function ranges/failure epilogues and native verifier tests | RtlLookupFunctionEntry + RtlVirtualUnwind + real OS unwind/exception test on generated Sharnou code |
| **NC.3B.4** | CPUID request/result wire ABI | Freeze 8-byte request, 16-byte little-endian four-register response, status, ownership/lifetime and bounds | Schema, host-buffer and malformed-length tests; no CPUID execution |
| **NC.3B.5** | CPUID backend emitter fixture | Validate instruction bytes and output staging without executing CPUID | Static byte checks and PE import verification; execution remains disabled |
| **NC.3B.6** | Exact-head CPUID execution gate | Formal GO/NO-GO review after B.2–B.5; only then authorize one CPUID query path | Windows runtime tests for exact nonzero leaf/subleaf, atomic four-register output and RBX preservation |
| **NC.3B.1A** | Stack-probe boundary hardening | Optional extra tests for aligned 0x1000/0x1010 frame edges and different page-size environments | Windows tests if a supported environment can exercise those exact cases |
| **NC.3C** | Windows processor-group API boundary | Import declarations, IAT builder, PE verifier, group enumeration and affinity restoration | Missing-API, topology, group-boundary and restore-failure tests |
| **NC.3D** | XGETBV/XCR0 observation | Gate XGETBV on XSAVE+OSXSAVE; per-logical-processor XCR0 and feature requirements | Positive/negative prerequisite and OS-usable-state tests |
| **NC.3E** | Processor identity and provenance-bound profiles | Vendor/family/model/stepping, hypervisor reporting and per-feature source lineage | REA-reviewed profile fields, SimNow excluded, explicit UNKNOWN behavior |
| **NC.3F** | Per-logical-processor snapshot | Group-aware affinity, repeated snapshots, topology drift and partial-result semantics | Multi-group Windows evidence where runner exposes it |
| **NC.3G** | Sharnou Engine integration | Expose observation via Engine-owned memory and public Sharnou API only | Engine-only install/deployment and real PC runtime acceptance |

**Next executable target: NC.3B.2 — RBX preservation and caller-sentinel qualification.** CPUID emission and execution remain unauthorized until the B.2–B.6 GO gates are proven.

## 10. Evidence references

- Microsoft, [x64 Calling Convention](https://learn.microsoft.com/en-us/cpp/build/x64-calling-convention?view=msvc-170): volatile/nonvolatile registers, parameter registers, alignment, shadow space and unwindability.
- Microsoft, [x64 Prolog and Epilog](https://learn.microsoft.com/en-us/cpp/build/prolog-and-epilog?view=msvc-170): fixed stack allocations at least one page must be probed before RSP is modified.
- Stage 7A exact-head Windows run [47341721169](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47341721169).
- DLL / host / String ABI exact-head Windows run [47341721205](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47341721205).
- NC.3A static contract run [47343719150](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47343719150).

These documents are linked as technical references. Their text is not copied into Sharnou source. Any future copying or redistribution remains subject to REA and applicable terms.

## 11. NC.3B.1 completion record — 2026-12-04

- Final combined source/test/workflow head: 1d18c5110fa23061510c86f928b3da0a9d985256.
- Compiler/R2.6/R2.7/Stage 7A/stack-probe run [47352333507](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47352333507), job 145107728603: SUCCESS. R2.6 170/170; R2.7 158/158; frozen Stage 7A 23/23; NC.3B.1 separate stack-probe step passed; R2.7.10 binding passed for 124 tracked inputs.
- DLL/host/ABI/stack-probe run [47352333682](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47352333682), job 145107729030: SUCCESS. DLL profile 26/26; host invocation 33/33; String ABI 11/11; Stage 7A 23/23; NC.3B.1 4/4.
- Isolated stack-probe run [47352234261](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47352234261), job 145107387280: SUCCESS, 4/4; frame size 0x36A0; executable SHA-256 903C45CDF3A0BFE11F09B9D9EB0C34684F01610CAB00FF293C1CA571211D743F.
- The user's PC installation policy remains: Sharnou Engine.exe is the only program permitted to be downloaded and installed. CI used pre-provisioned Windows runner software only. No external program was installed on the user's PC.
- No CPUID/XGETBV instruction was emitted or executed. NC.3B remains NO_GO_FOR_CPUID_EXECUTION due to RBX preservation, unwind policy and wire-ABI ownership/length decision.

### NC.3A revalidation on NC.3B candidate — run 47354563013

The NC.3B branch workflow now reruns the NC.3A schema/semantic suite on the exact candidate head. Run [47354563013](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47354563013), job 145115539780, head 2e303b5f27ca2da9a527b2a68dd23fbf015bebc1, passed NC.3A 62/62, R2.6 170/170, R2.7 158/158, frozen Stage 7A 23/23, NC.3B.1 stack-probe 4/4, and R2.7.10 evidence binding for 124 inputs. Artifact 15851541082 (12,205 bytes; ZIP SHA-256 08bca1aad403d38e7a4060ffb524642a85821ec512c2632ce5323966f26b9fd1). This closes the contract-suite regression on the current NC.3B candidate, not native CPUID qualification.


## 12. NC.3B.2 completion record — 2026-12-04

- Exact code/test/workflow HEAD: `60dfda74a9efc0dec565a9ccf9f28a1e1d048b6e`.
- Compiler / NC.3A / R2.6 / R2.7 / Stage 7A / B.1 / B.2 run [47357551459](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47357551459), job `145126013755`: SUCCESS. NC.3A 62/62; R2.6 170/170; R2.7 158/158; Stage 7A 23/23; NC.3B.1 4/4; NC.3B.2 12/12; exact-head evidence binding PASS for 124 tracked inputs.
- DLL / host / String ABI / Stage 7A / B.1 / B.2 run [47357551404](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47357551404), job `145126013892`: SUCCESS. DLL profile 26/26; host invocation 33/33; String ABI 11/11; Stage 7A 23/23; NC.3B.1 4/4; NC.3B.2 12/12.
- RBX test DLL SHA-256: `c5043d566de8b58d018d1c9dc47e2a9723e0bd1fcc120a7c6cf7fd0303a5a431`.
- Compiler evidence artifact [15853647335](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47357551459/artifacts/15853647335), 12,208 bytes; ZIP SHA-256 `cde0ff677b84fe4373502923f5973396a7fdb362b549614490ef8acb6e3d92ed`.
- DLL/host evidence artifact [15851599007](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47357551404/artifacts/15851599007), 6,113 bytes; ZIP SHA-256 `35eb43bd0e665f8849b80a24650ad52b69acf2262ba307e85a0fff7bdb3a11b9`.
- An earlier B.2 harness attempt failed with a PowerShell 5.1 reflection error for `[object]::Null`; the test was corrected to pass `$null`, and both current-head workflows then passed. The failed attempt is retained in run history.
- Only the test caller thunk has a dynamic runtime-function/unwind record. No Sharnou-generated PE .pdata/.xdata or Exception Directory was added; B.3 remains open.
- No CPUID/XGETBV instruction was emitted or executed. Capture of the real CPUID EBX output before restoring RBX remains B.5/B.6 work. Overall status remains `NO_GO_FOR_CPUID_EXECUTION`.


## 13. NC.3B.3 unwind readiness review — 2026-12-04

- Design report: Docs/NC.3B.3-Win64-Unwind-Metadata-Readiness-Design.md.
- Review baseline: 60dfda74a9efc0dec565a9ccf9f28a1e1d048b6e.
- Static finding: no .pdata/.xdata sections, no Exception Directory (index 3), no RUNTIME_FUNCTION table, and no OS unwinder qualification exist in current PE output.
- Encodable prologue candidate: PUSH RBP / MOV RBP,RSP / volatile page-probe / SUB RSP,FrameSize. Candidate unwind codes: UWOP_PUSH_NONVOL RBP, UWOP_SET_FPREG RBP with offset zero, UWOP_ALLOC_LARGE with the appropriate encoding. A future CPUID adapter must save RBX in its prologue and represent it with UWOP_SAVE_NONVOL/FAR or a separately qualified chained range.
- Found code-layout problem: the DynamicLibrary shared __runtime_fail epilogue returns through the active function's RBP and cannot be represented by one fixed RUNTIME_FUNCTION range when each function has its own frame. Emit per-function error epilogues or formally split/chained ranges.
- No unwind metadata was implemented in this review. No RtlLookupFunctionEntry/RtlVirtualUnwind or actual exception propagation test was run.
- NC.3B.3 remains a hard blocker. CPUID/XGETBV remains not emitted or executed.
