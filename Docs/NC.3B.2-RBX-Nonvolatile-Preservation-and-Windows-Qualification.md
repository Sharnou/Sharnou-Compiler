# NC.3B.2 — RBX Nonvolatile Preservation and Windows Caller-Sentinel Qualification

**Date:** 2026-12-04  
**Branch:** nc3b/readiness-audit  
**Qualified source/test/workflow HEAD:** 60dfda74a9efc0dec565a9ccf9f28a1e1d048b6e  
**Tracking:** [Issue #151](https://github.com/Sharnou/Sharnou-Compiler/issues/151)  
**PR #152:** OPEN / DRAFT / UNMERGED  
**Decision:** WINDOWS_CI_PASS_RBX_PRESERVATION_FIXTURE_ONLY; overall CPUID execution remains NO_GO.

## 1. Scope

NC.3B.2 verifies that Sharnou's native code-emission path can preserve a nonvolatile Windows x64 register when generated code deliberately overwrites it. This is a prerequisite for CPUID because the instruction writes EBX while RBX is nonvolatile under the Windows x64 calling convention. Microsoft's x64 ABI identifies RBX as nonvolatile; callers expect its value to be preserved across calls. citeturn403534search0turn403534search3

This qualification deliberately does not add or execute CPUID or XGETBV. It tests the save/restore mechanism using a dedicated compiler-test intrinsic that is absent from ordinary compiler invocations.

## 2. Exact source and fixture

| File | Git blob SHA-1 | Role |
|---|---|---|
| Stage0/SharnouCompiler.ps1 | 9aa87eb6a547ed1d146eeb79b9ad1324c121c3e6 | RBX frame load/store emitters and opt-in test intrinsic |
| Examples/NC3B/RbxAbiProbe.sharnou | e61e3314e9ec108f81d87fa5b989e19b770db4c8 | Minimal exported native DLL fixture |
| Tests/Test-RbxAbiPreservation.ps1 | 6f0e9e8bae9d7f15f89244eb2be3602f986dba9e | Emitted-byte, PE, native call, and caller-sentinel tests |
| .github/workflows/nc3b-stage7a-control-flow.yml | 2a176e30518d04053ddcc5dd2ac53f24c8238505 | Full compiler/NC3A/R2.6/R2.7/B1/B2 Windows gate |
| .github/workflows/nc3b-pe-dll-export-profile.yml | 874161efef019f13ca42c29cb08855a26e9a0054 | DLL/host/ABI/B1/B2 Windows gate |

Git blob identifiers above are Git SHA-1 object IDs, not raw-file SHA-256 values.

## 3. Implementation

The compiler now has two explicit frame helpers:

- Emit-StoreRbxFrame emits 48 89 9D disp32 — store RBX to the selected RBP-relative frame slot.
- Emit-LoadRbxFrame emits 48 8B 9D disp32 — restore RBX from that exact slot.

The compiler accepts -EnableInternalAbiTestIntrinsics; without it, the sh_abi_test_rbx_clobber intrinsic is not registered and user source receives a source-located compiler error. With this explicit test-only switch, the test fixture generates this sequence:

1. Save the incoming RBX to a compiler-owned frame slot.
2. Deliberately overwrite RBX with 0x1122334455667788.
3. Reload RBX from the same frame slot.
4. Return a separate success status in EAX.

The intrinsic is not a public Sharnou Engine API and is not enabled by default. The generated DynamicLibrary output remains within the existing no-OS-import export profile.

## 4. Native caller-sentinel test

The Windows PowerShell 5.1 test host:

1. Compiles the DLL using the Sharnou compiler and the explicit test-only switch.
2. Runs the independent Sharnou PE verifier under the existing DynamicLibrary profile.
3. Scans the generated .text for the exact contiguous save / deliberate clobber / same-slot restore sequence.
4. Loads the DLL with LoadLibraryW and resolves Sharnou_RE_RbxAbiProbe using GetProcAddress.
5. Calls the export through the existing four-slot Win64 pointer/length ABI.
6. Builds a small raw AMD64 caller thunk using the test's own byte array (no assembler). The thunk saves its own caller's RBX, reserves the required 32-byte home area, installs sentinel 0xA1B2C3D4E5F60718, calls the real Sharnou DLL export, reads RBX after return, restores its own caller's RBX, and returns the observed value.
7. Registers a runtime-function/unwind description for the test caller thunk with RtlAddFunctionTable, then removes it during cleanup. This is host test-fixture metadata; it does not add unwind metadata to the Sharnou-generated DLL.

The observed RBX after the generated Sharnou export returned was exactly 0xA1B2C3D4E5F60718. The compiler's own generated test code was also inspected to confirm the overwritten register value is reloaded from the identical frame displacement before return.

The caller thunk's function table is intentionally registered dynamically for the test wrapper. Microsoft's x64 exception-handling documentation requires runtime-function/unwind data for nonleaf functions and describes static .pdata/.xdata tables or registered dynamic function tables. citeturn367251search2

## 5. Exact-head Windows CI evidence

Both workflows ran against the same code/test/workflow HEAD, 60dfda74a9efc0dec565a9ccf9f28a1e1d048b6e.

### Compiler / complete regression gate

[Run 47357551459](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47357551459), job 145126013755 — SUCCESS.

| Suite | Result |
|---|---:|
| NC.3A processor observation contract | 62/62 |
| R2.6 frozen contracts | 170/170 |
| R2.7.1–R2.7.10 cross-artifact audits | 158/158 |
| Frozen Stage 7A | 23/23 |
| NC.3B.1 stack probe | 4/4 |
| NC.3B.2 RBX preservation | 12/12 |
| R2.7.10 evidence binding | PASS, 124 tracked inputs |

Uploaded artifact: [15853647335](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47357551459/artifacts/15853647335), 12,208 bytes, ZIP SHA-256 cde0ff677b84fe4373502923f5973396a7fdb362b549614490ef8acb6e3d92ed.

### DLL / native host / ABI regression gate

[Run 47357551404](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47357551404), job 145126013892 — SUCCESS.

| Suite | Result |
|---|---:|
| PE32+ DLL export profile | 26/26 |
| Actual DLL host invocation | 33/33 |
| Internal String pointer/length ABI | 11/11 |
| Frozen Stage 7A | 23/23 |
| NC.3B.1 stack probe | 4/4 |
| NC.3B.2 RBX preservation | 12/12 |

Uploaded artifact: [15851599007](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47357551404/artifacts/15851599007), 6,113 bytes, ZIP SHA-256 35eb43bd0e665f8849b80a24650ad52b69acf2262ba307e85a0fff7bdb3a11b9.

The Sharnou-generated RBX test DLL SHA-256 was c5043d566de8b58d018d1c9dc47e2a9723e0bd1fcc120a7c6cf7fd0303a5a431.

An earlier B.2 attempt failed because the PowerShell 5.1 reflection host does not expose [object]::Null; the harness was corrected to use $null, then both exact-head workflows passed. The failure is retained in CI history and is not counted as a qualification pass.

## 6. Qualification boundary and remaining risks

NC.3B.2 demonstrates:
- the Sharnou emitter can save and restore RBX in a generated frame;
- the emitted test path overwrites RBX and reloads the original value from the same slot;
- an actual 64-bit Windows caller observes its original RBX sentinel after the Sharnou-generated DLL function returns;
- the test-only intrinsic is unavailable without the explicit compiler switch;
- no OS import was added to the generated DLL.

NC.3B.2 does not demonstrate:
- CPUID instruction emission or execution;
- capturing CPUID's EBX output before restoring caller RBX;
- nonzero leaf/subleaf fidelity or atomic EAX/EBX/ECX/EDX result capture;
- Sharnou PE .pdata/.xdata generation, Exception Directory validation, or exception unwinding through Sharnou-generated code;
- a frozen public 8-byte request / 16-byte result buffer ABI or Engine-owned buffer lifetime;
- full Windows x64 ABI conformance for arbitrary Sharnou functions.

The dynamic unwind record belongs only to the test caller thunk. Sharnou-generated nonleaf functions still have no qualified static unwind metadata. The overall readiness decision therefore remains NO_GO_FOR_CPUID_EXECUTION.

## 7. Next milestones

1. **NC.3B.3 — Win64 unwind model:** specify function-range accounting, .pdata/.xdata emission, unwind-code generation and the large-frame/RBP relationship; prove with PE verifier plus RtlLookupFunctionEntry / RtlVirtualUnwind and a real exception/unwind test. Current RBP points to the pre-allocation stack top, while UNWIND_INFO frame-register offsets are limited; decide whether to omit the frame-register field and encode the fixed allocation, or change frame layout.
2. **NC.3B.4 — result wire ABI:** freeze the 8-byte leaf/subleaf request and 16-byte little-endian EAX/EBX/ECX/EDX response, statuses, buffer ownership/lifetime, null/range/length checks and failure cleanup.
3. **NC.3B.5 — isolated CPUID emitter fixture:** validate opcode bytes, leaf/subleaf input transfer, output staging and RBX-save placement, while execution remains disabled.
4. **NC.3B.6 — GO/NO-GO checkpoint:** only after B.3–B.5 and exact-head Windows evidence may one CPUID instruction path be authorized for native testing.
5. Later NC.3C/3D: processor-group API/import-table support and gated XGETBV/XCR0 observation.

No C++, C++ wrappers, CMake, external compiler/assembler/linker, AOCL build dependency, SimNow mock data or vendor contact was introduced. The only program permitted to be downloaded/installed on the user's PC remains Sharnou Engine.exe. REA continues to govern any external source/data/documentation use.

## 8. Preserved normative gates

- E.3.6.5 source admission: BLOCKED.
- E.3.6.6: BLOCKED.
- E.3.6.7: 0 / NOT_FROZEN.
- Decoder A/B: NOT AUTHORIZED.
- DPRB: NOT RUN.
- E.3.6.11: NOT COMPLETE.
