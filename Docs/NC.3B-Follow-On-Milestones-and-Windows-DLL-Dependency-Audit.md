# NC.3B–NC.3G — Follow-on Milestone Roadmap and Windows DLL Dependency Audit

**Roadmap baseline:** NC.3B.2 exact source/test/workflow head `60dfda74a9efc0dec565a9ccf9f28a1e1d048b6e`  
**Status:** Planning and dependency audit only. No new compiler behavior or CPUID execution is authorized by this document.  
**CPUID state:** `NO_GO_FOR_CPUID_EXECUTION`.

## 1. Verified answer: Kernel32.dll and ntdll.dll

The files and reports on branch `nc3b/readiness-audit` were inspected, including `Stage0/SharnouCompiler.ps1`, `Tests/Test-RbxAbiPreservation.ps1`, the NC.3B readiness report, and the NC.3B.1/3B.2 evidence records.

### 1.1 Existing compiler-generated EXE import table

The compiler source's fixed import map contains exactly these four DLL names for its current standard EXE profile:

1. `KERNEL32.dll`
2. `USER32.dll`
3. `D3D11.dll`
4. `DXGI.dll`

This is the existing Stage0 executable import profile. NC.3B.1 did not add to it. The list is a source-level inventory of that profile, not a claim that every arbitrary PE emitted by every output mode has the same imports.

### 1.2 NC.3B.1 — stack probing

NC.3B.1 did **not** add `ntdll.dll`, `Kernel32.dll`, or any other DLL. Its page-probe sequence is emitted directly by Sharnou using volatile RAX/R10, 4 KiB page touches, an exact final-target touch, and a final stack subtraction. The implementation expressly avoids `__chkstk`, CRT calls, and external helper imports.

### 1.3 NC.3B.2 — RBX preservation

The Sharnou-generated RBX test DLL uses the current no-import PE32+ DLL profile. Its generated image does not import `Kernel32.dll` or `ntdll.dll`.

The **Windows PowerShell test harness**, separately, creates P/Invoke declarations against `kernel32.dll` for:
- `LoadLibraryW`, `GetProcAddress`, `FreeLibrary`;
- `VirtualAlloc`, `VirtualProtect`, `VirtualFree`;
- `RtlAddFunctionTable`, `RtlDeleteFunctionTable`.

The dynamic runtime-function table applies to the raw test-caller thunk. It is not static unwind metadata in the Sharnou DLL. Microsoft documents `RtlAddFunctionTable` and `RtlDeleteFunctionTable` as Kernel32.dll APIs.

**No inspected NC.3B source or test declares an explicit import of `ntdll.dll`.** This does not claim that Windows never maps ntdll into a process; it distinguishes OS process modules from PE imports or DLLs shipped by Sharnou.

### 1.4 NC.3B.3 — required OS unwind tests

For the planned Windows qualification harness, Microsoft documents `RtlLookupFunctionEntry` and `RtlVirtualUnwind` as Kernel32.dll APIs. Therefore:
- The Windows **test harness** may use the OS-provided `Kernel32.dll` entry points.
- The Sharnou-generated executable/DLL under test should not gain new imports merely to describe its own unwind metadata.
- `ntdll.dll` is not a required direct import for this milestone.
- The actual import table and loaded-module inventory must still be captured from the tested image/process before any final numeric DLL count is reported.

No original Windows DLL binary needs to be acquired, copied, bundled, renamed, patched, or redistributed.

## 2. NC.3B.3 implementation submilestones

The existing NC.3B.3 design review found that the current Sharnou PE writer lacks `.pdata`, `.xdata`, and Exception Directory index 3. It also identified a shared `__runtime_fail` epilogue whose frame-dependent behavior cannot safely be represented by one universal function-unwind record. The following work order resolves code layout before emitting metadata.

### NC.3B.3A — Function-boundary and epilogue ownership repair

- Inventory every emitted function and every branch/call/return/failure path.
- Establish exact non-overlapping code ranges and prologue/epilogue boundaries.
- Replace the shared frame-dependent `__runtime_fail` tail with per-function failure epilogues, or prove a standards-conforming split/chained-range design with independent tests.
- Record final prologue operations and instruction-boundary offsets in the compiler's internal function model.
- Keep the current generated PE behavior and all frozen regression suites unchanged.

**Exit:** a machine-readable function-layout map, zero shared ambiguous epilogues, and tests proving each epilogue belongs to exactly one function range.

### NC.3B.3B — Sharnou-native unwind encoder

- Encode AMD64 version-1 `UNWIND_INFO` only for prologue operations actually emitted.
- Cover the current `PUSH RBP`, `MOV RBP,RSP`, page-probe sequence, and final stack allocation.
- Use `UWOP_PUSH_NONVOL`, `UWOP_SET_FPREG`, and the appropriate `UWOP_ALLOC_LARGE` encoding.
- Add RBX save metadata only when an actual production prologue saves RBX at a defined unwindable stack location.
- Emit deterministic, aligned `.xdata` records.
- Fail closed on unsupported prologue forms or overflow.

**Exit:** independent golden vectors and byte-for-byte reproducible `.xdata` for every supported prologue shape.

### NC.3B.3C — PE `.pdata` and Exception Directory integration

- Emit sorted 12-byte `RUNTIME_FUNCTION` records with image-relative RVAs.
- Emit the PE32+ Exception Directory at data-directory index 3.
- Validate section permissions, RVA ownership, range boundaries, alignment, and directory size.
- Preserve existing import-table layout; no new DLL dependency is introduced for static unwind metadata.

**Exit:** compiler-generated EXE and DLL fixtures with complete, internally consistent exception metadata, verified independently.

### NC.3B.3D — Independent PE verifier and adversarial corpus

- Parse every `RUNTIME_FUNCTION` and referenced `UNWIND_INFO` independently of compiler emitter structures.
- Reject malformed sort order, overlapping ranges, out-of-image RVAs, unsupported flags/version/opcodes, invalid `OpInfo`, invalid code offsets, truncated multi-slot operands, and alignment/padding defects.
- Include no-directory, leaf-function, valid nonleaf, stack-probe, and nonvolatile-save fixtures.
- Never execute malformed mutation images.

**Exit:** at least 20 named negative mutations and all valid fixture controls pass on exact source head.

### NC.3B.3E — Windows OS lookup and virtual-unwind qualification

- Use the Windows runner's documented Kernel32.dll exports in the test harness: `RtlLookupFunctionEntry` and `RtlVirtualUnwind`.
- Query PCs in every supported nonleaf fixture and assert exact image base and function-record identity.
- Seed a controlled `CONTEXT`; validate recovered caller RIP/RSP and nonvolatile register values.
- Cover legal prologue/body/epilogue PC boundaries, leaf controls, and missing-entry controls.
- Add a real OS exception/stack-walk integration test where the harness can safely force a controlled exception through a Sharnou-generated frame.
- Distinguish static PE verification from OS lookup, virtual-unwind, and actual exception-propagation results.

**Exit:** Windows exact-head evidence with all required API observations, no skipped cases, raw inputs/results, process exit status, and SHA-256 inventory.

### NC.3B.3F — Exact-head integration and closure

- Re-run NC.3A 62/62, R2.6 170/170, R2.7.1–R2.7.10 158/158, Stage 7A 23/23, NC.3B.1 4/4, and NC.3B.2 12/12 without modifying their frozen sources.
- Run the new emitter, verifier mutation, Windows lookup and virtual-unwind suites.
- Bind every test result and artifact to the exact tested commit.
- Inspect actual generated PE imports and process modules; report separately: Sharnou-shipped DLL files, PE-imported DLL names, and OS-loaded modules.
- Keep the candidate draft/unmerged until independent evidence inspection is complete.

**Exit:** complete deterministic evidence ZIP, all regressions green, independently inspected exact-head report, and explicit technical acceptance. No CPUID authorization is implied.

## 3. Subsequent NC.3B milestones

### NC.3B.4 — CPUID Request/Result Wire ABI and Engine Buffer Ownership

Freeze a bounded binary contract without executing CPUID:
- Request: exactly 8 bytes, little-endian `leaf_eax` followed by `subleaf_ecx`.
- Response: exactly 16 bytes, little-endian `EAX`, `EBX`, `ECX`, `EDX`.
- Return status separately from the raw four-register record.
- Define null-pointer, exact-length, address-range, alignment, writable-buffer, ownership, lifetime, reentrancy, and failure/no-partial-write rules.
- Avoid conversion of arbitrary uint32 bit patterns through the compiler's signed 32-bit Integer type.
- Prototype the ABI with host-created buffers; reserve the Engine-owned allocation API for a separately tested Engine integration.

**Exit:** schema, ABI document, host-buffer tests, malformed input/output tests, and zero CPUID instruction execution.

### NC.3B.5 — CPUID Emitter Fixture with Execution Disabled

- Add the gated Sharnou-owned CPUID byte-emission path only after B.3/B.4 are accepted.
- Generate a fixture containing the intended instruction sequence, including correct input placement, output staging, and RBX save/capture/restore order.
- Validate exact emitted bytes, instruction boundaries, unwind metadata, output stores, and PE import-table invariance.
- Make the fixture non-executable by the test harness: the workflow must prove that it compiled and statically verified the bytes but did not invoke the instruction.
- Preserve the test-only and production feature gates; no accidental default enablement.

**Exit:** byte-level and PE verification pass, capture-before-restore ordering is statically proven, runtime execution remains demonstrably disabled.

### NC.3B.6 — Final Evidence-Bound CPUID GO/NO-GO Review

Review all prerequisite evidence: B.1 stack probe, B.2 RBX preservation, B.3 unwind/OS qualification, B.4 wire ABI, B.5 emitter fixture, exact-head regression runs, import-table inventory, and Engine buffer ownership boundary.

**Exit:** machine-readable GO or NO-GO decision bound to exact source/workflow SHAs. A GO decision permits only the specifically scoped first CPUID execution experiment; it does not authorize unrestricted CPU profiling or XGETBV.

### NC.3B.7 — First CPUID Runtime Qualification (separate authorization)

Only after an explicit B.6 GO:
- Execute a tightly scoped known leaf/subleaf request on Windows.
- Verify exact input leaf/subleaf fidelity, atomic four-register output and caller RBX sentinel preservation.
- Include unsupported-leaf and hypervisor-present handling without overclaiming hardware capability.
- Retain CPU vendor-independent test assertions and environment metadata.
- Do not collect or upload a persistent hardware fingerprint.

**Exit:** exact-head Windows runtime report; no automatic promotion or profile upload.

## 4. Wider processor-observation milestones

### NC.3C — Windows Processor-Group API and Import Boundary

Add only the Windows APIs needed for correct multi-group processor enumeration and affinity control. Extend the Sharnou import descriptor builder, IAT layout, API declaration tables, verifier allowlist, missing-export diagnostics, and ABI tests as one coordinated change. Explicitly test affinity restoration and failure paths. No silent dynamic import resolution.

**Exit:** API/loader/import tests, group enumeration tests, affinity restore tests, and PE import inventory. This is the first planned milestone that may intentionally expand Sharnou's Windows API imports.

### NC.3D — XGETBV/XCR0 OS-State Qualification

After CPUID prerequisites are accepted, gate XGETBV on the architectural XSAVE and OSXSAVE prerequisites. Validate XCR0 state and feature usability; distinguish processor-reported features from features usable under the current OS configuration. Preserve raw values and failure states. Do not infer usable AVX-family support from CPUID alone.

**Exit:** positive/negative prerequisite tests, per-processor state checks, and evidence showing OS-usable versus merely reported capability.

### NC.3E — Processor Identity and Provenance-Bound Profiles

Record vendor, family, model, stepping, hypervisor-present state, and capability provenance. Separate architectural facts from vendor recommendations and implementation-specific behavior. REA must adjudicate every external reference/data source before derived content is copied, adapted, or redistributed. Preserve unknown/unavailable values rather than guessing. No SimNow-derived mock data enters the admitted corpus unless independently cleared.

**Exit:** schema, source register, evidence lineage, and REA disposition for every profile field.

### NC.3F — Per-Logical-Processor Snapshots

Collect per-logical-processor records using group-aware affinity. Record processor/group identity, affinity transition, query status, topology drift, repeated-snapshot consistency, and partial-result semantics. Restore the caller's original affinity in all success/failure paths. Never silently represent a partial scan as complete.

**Exit:** multi-group Windows evidence when the runner exposes multiple groups; otherwise report the environment limitation and preserve deterministic simulator-free tests.

### NC.3G — Sharnou Engine Integration

Expose the accepted observation contract through Engine-owned buffers and a documented Sharnou API. Keep processor observation isolated from rendering/gameplay initialization. Provide capability queries, UNKNOWN/UNAVAILABLE semantics, telemetry consent controls, and deterministic fallback behavior. No persistent hardware fingerprinting or upload by default.

**Exit:** Engine-level tests, Windows runtime acceptance, performance measurement, and deployment verification under the Sharnou Engine-only user-PC installation policy.

## 5. Future platform runtime plan — transparent Sharnou-owned components

A future goal may be to reduce direct dependencies on individual Windows DLL exports by building Sharnou-owned platform/runtime components. The safe and technically sound design is a **clearly identified compatibility layer**, not a disguised or impersonating copy of `Kernel32.dll` or `ntdll.dll`.

Proposed future workstream: **NC.PLAT.1 — Sharnou Native Platform Runtime**:
- Use distinct file names and a Sharnou-owned namespace, such as `Sharnou.Platform.Win32.dll` and `Sharnou.Runtime.dll`.
- Implement only documented, needed abstractions with independently written code and tests.
- Keep API provenance, copyright notices, dependencies, and build identity transparent.
- Do not export fake Microsoft module identities, impersonate Windows DLL names, alter OS binaries, or conceal process/module provenance.
- Retain the Windows OS boundary wherever kernel, loader, graphics-driver, or other privileged OS services are required. A compatibility wrapper cannot make those operating-system dependencies disappear.
- If the strategic requirement is zero third-party DLL payload, use a Sharnou-owned runtime linked into Sharnou's own executables where technically appropriate; do not replace or masquerade as protected OS components.

This preserves the goal of owning more runtime functionality while avoiding DLL search-order confusion, accidental system substitution, integrity failures, and misleading anonymity claims.

## 6. Repository and user-PC constraints

- GitHub Actions may use only already-provisioned runner components; no setup action, package installation, external compiler/assembler/linker, or toolchain bootstrap.
- The only permitted program to be downloaded/installed on the user's PC remains Sharnou Engine.exe.
- No C++, C++ wrappers, CMake, external compiler, or external linker.
- REA must be recorded for any external source, binary, dataset, or documentation copied, adapted, or redistributed.
- No Windows system DLL binary is to be copied into the repository, build artifacts, or Sharnou distribution.

## 7. Normative references

- Microsoft x64 exception handling: https://learn.microsoft.com/en-us/cpp/build/exception-handling-x64
- Microsoft PE format: https://learn.microsoft.com/en-us/windows/win32/debug/pe-format
- Microsoft RtlAddFunctionTable: https://learn.microsoft.com/en-us/windows/win32/api/winnt/nf-winnt-rtladdfunctiontable
- Microsoft RtlDeleteFunctionTable: https://learn.microsoft.com/en-us/windows/win32/api/winnt/nf-winnt-rtldeletefunctiontable
- Microsoft RtlLookupFunctionEntry: https://learn.microsoft.com/en-us/windows/win32/api/winnt/nf-winnt-rtllookupfunctionentry
- Microsoft RtlVirtualUnwind: https://learn.microsoft.com/en-us/windows/win32/api/winnt/nf-winnt-rtlvirtualunwind

**Final status:** This roadmap records the verified DLL dependency distinction and dependency-ordered future milestones. It does not mark NC.3B.3 implemented, authorize CPUID execution, or claim any future component has been built or tested.
