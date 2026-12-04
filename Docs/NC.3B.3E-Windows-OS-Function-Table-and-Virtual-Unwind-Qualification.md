# NC.3B.3E — Windows OS Function-Table and Virtual-Unwind Qualification

**Status:** IMPLEMENTED / HEAD-SPECIFIC WINDOWS OS QUALIFICATION GATE / LANGUAGE-SPECIFIC SEH DISPATCH NOT QUALIFIED  
**Parent:** NC.3B.3D independent PE unwind verifier  
**Qualified verifier baseline:** NC.3B.3D exact-head Windows parser qualification 45/45, incorporated into the NC.3B.3E run below  
**Platform:** Windows x64, existing pre-provisioned GitHub-hosted runner  
**OS APIs:** Kernel32.dll documented exports only; no direct ntdll.dll import.

## 1. Objective

Prove that Windows can find and interpret static unwind metadata in an actual Sharnou-generated PE32+ image. A PE parser PASS is necessary but not sufficient. The test must query the loaded image's registered static function table with RtlLookupFunctionEntry and invoke the operating system's RtlVirtualUnwind against controlled x64 CONTEXT and stack-memory states.

This milestone qualifies Windows table lookup and virtual unwinding for the admitted Sharnou prologue/body/epilogue forms. It does not add language-specific exception handlers or claim complete structured-exception interoperability unless the additional dispatch test in Section 9 also passes.

## 2. Exact OS API boundary

The PowerShell 7 x64 harness may dynamically declare these documented Kernel32.dll APIs:
- LoadLibraryW / FreeLibrary for mapping the Sharnou test DLL.
- GetProcAddress for resolving the Sharnou exports under test.
- VirtualAlloc / VirtualFree for aligned CONTEXT and synthetic stack storage.
- RtlLookupFunctionEntry for static module function-table lookup.
- RtlVirtualUnwind for the actual operating-system unwind operation.
- GetLastError where required to preserve a failing Win32 status.

Microsoft's API references list Kernel32.dll as the documented DLL for RtlLookupFunctionEntry and RtlVirtualUnwind. No direct ntdll.dll import, copy, bundled binary, or replacement is required.

The Sharnou-generated DynamicLibrary under test must retain its no-import profile. The harness's P/Invoke declarations are not imports in the generated Sharnou image. No new production imports are permitted by NC.3B.3E.

## 3. Test artifact and static table isolation

Each run must:
1. Compile actual Sharnou source into a PE32+ DynamicLibrary using the candidate Stage0 compiler.
2. Run SharnouPEVerify and the independent NC.3B.3D verifier before mapping.
3. Record the PE SHA-256, source/test/workflow commit, section map, Exception Directory, decoded .pdata/.xdata inventory and export list.
4. Map that exact DLL with LoadLibraryW.
5. Obtain its actual loaded image base.
6. Query PCs whose virtual addresses are inside the loaded Sharnou image.
7. Confirm RtlLookupFunctionEntry returns a static function-table entry belonging to that module, not a dynamically registered test-thunk table or a host-runtime function.
8. Compare the returned entry's three fields to the independently parsed PE file values plus the loaded image base.

No test may use RtlAddFunctionTable to register a synthetic replacement for the Sharnou module's .pdata. RtlAddFunctionTable from the older NC.3B.2 caller-thunk test is a separate dynamic-table control and must not be counted as static Sharnou PE qualification.

## 4. RtlLookupFunctionEntry cases

For every nonleaf function/range:
- Query a ControlPc in the function body.
- Query legal prologue boundaries: before PUSH RBP; after each PUSH_NONVOL; during the volatile page-probe loop; immediately after SUB RSP but before frame-pointer LEA; immediately after LEA RBP,[RSP+0xF0]; and after parameter-home stores.
- Query legal epilogue boundaries: at the LEA stack-trim instruction, at each supported POP, and at RET where the function-table semantics permit the PC to be considered inside the function.
- Query each range's BeginAddress-1, final byte at EndAddress-1, and exclusive EndAddress. Resolve adjacent ranges from the complete link map: a predecessor's EndAddress may be the next function's BeginAddress and must resolve to that next entry, not be blindly asserted null.
- The v1 profile has one range per nonleaf function and flags=0; any split/chained range is a hard rejection, not an alternate accepted path.
- Assert null for a genuine leaf function with no runtime-function entry, and assert non-null for every expected nonleaf PC.
- Validate returned BeginAddress, EndAddress, UnwindData, image base, and containing module.

Do not query arbitrary mid-instruction PCs and then treat an unpredictable state as a compiler failure. Every probe PC must be recorded as a verified instruction boundary with its intended prologue/body/epilogue phase.

## 5. RtlVirtualUnwind synthetic-context test design

The test harness must allocate and initialize real, suitably aligned native memory for:
- an AMD64 Windows CONTEXT record using the architecture's documented field layout and required alignment;
- a committed writable synthetic stack region large enough for the tested frame;
- optional nonvolatile context-pointer outputs if the selected signature uses them.

Do not assume a host-language structure layout without verifying offsets and size on the 64-bit runner. Record the CONTEXT size, alignment, key register offsets, and the test harness's layout self-checks. The stack region must be committed and bounded; every address used by the unwinder must be inside that allocation.

### 5.1 Body-state synthetic frame

For the v1 RBP frame convention:
- Prologue order is PUSH RBP, additional nonvolatile PUSHes, page probe, SUB RSP,SubAllocationBytes, then LEA RBP,[RSP+0xF0].
- In the body, RBP = RSP + 0xF0 and RSP = RBP - 0xF0.
- Let n be the number of additional saved nonvolatile registers. The pushed-register bytes are 8*(n+1), including saved RBP.
- The topmost extra saved register (the last one pushed) is at RBP + SubAllocationBytes - 0xF0; the preceding saved registers follow at +8 byte intervals in reverse push order.
- The saved caller-RBP slot is at RBP + SubAllocationBytes - 0xF0 + 8*n.
- The caller return address is the next 8-byte slot after saved caller RBP.
- Fill each saved slot with a unique sentinel; do not assume [RBP] or [RBP+8] is the saved RBP/return address.
- volatile register values may be arbitrary; nonvolatile values are set to deliberate clobber patterns where a saved state is expected.

Call RtlVirtualUnwind with HandlerType=UNW_FLAG_NHANDLER (zero), the loaded image base, a legal ControlPc in the target function, the exact FunctionEntry returned by RtlLookupFunctionEntry, the CONTEXT pointer, handler-data output, establisher-frame output, and null context-pointers where supported.

Assert:
- recovered RIP equals the saved caller return address;
- recovered RSP equals the expected caller post-return stack pointer;
- recovered RBP equals the saved caller-RBP sentinel;
- each additional nonvolatile register is restored to its expected saved value for that exact code phase;
- no volatile register is incorrectly treated as a preserved value;
- establisher-frame output matches the documented frame calculation.

### 5.2 Prologue-state matrix

Construct separate synthetic contexts for:
1. PC before PUSH RBP.
2. PC immediately after PUSH RBP.
3. PC immediately after each additional saved-register PUSH.
4. PC within the page-probe loop before SUB RSP.
5. PC immediately after SUB RSP completes but before LEA RBP.
6. PC immediately after LEA RBP,[RSP+0xF0].
7. PC in a prologue parameter-home store after frame-pointer establishment, if the final prologue ledger classifies it as prologue.

Each context must represent the machine state that would exist at that instruction boundary, and CONTEXT.Rip must equal the ControlPc passed to RtlVirtualUnwind. The harness verifies the exact 40-byte stack-probe instruction stream directly in the raw PE and enumerates only decoder-verified instruction starts. The expected state is derived from the admitted function-ownership ledger; before OS calls, the independent NC.3B.3A ownership verifier checks the ledger's operation extents, prologue/epilogue bytes, stack allocation and frame-pointer encoding against the actual PE bytes. The Windows test does not treat arbitrary offsets or an unverified metadata report as instruction boundaries.

### 5.3 Epilogue-state matrix

Use the legal Windows x64 epilogue sequence established by NC.3B.3A:
- LEA RSP, [RBP + SubAllocationBytes - 0xF0] to trim the local allocation and position RSP at the saved-register push area;
- zero or more permitted nonvolatile POP instructions;
- RET.

The current Stage0 emitter's historic MOV RSP,RBP; POP RBP; RET sequence is not accepted as a legal x64 epilogue form. NC.3B.3A must replace it with a documented LEA form, and NC.3B.3E must prove OS epilogue recognition at every instruction boundary.

Construct contexts at:
- first epilogue instruction before LEA executes;
- immediately after LEA, at the first POP instruction (the prior version omitted this ControlPc);
- immediately after each reverse-order POP;
- immediately after POP RBP;
- RET instruction boundary.

Assert the complete caller RIP/RSP/nonvolatile sentinel set after virtual unwind.

### 5.4 Prologue-saved nonvolatile register recovery

NC.3B.3A v1 policy requires every nonvolatile register clobbered by a function to be saved in that function's prologue and restored by the legal epilogue. The synthetic body CONTEXT sets those registers to deliberate clobber values and verifies that RtlVirtualUnwind recovers the saved values from the fixed prologue push slots. Any body-only save interval or split/chained range is a hard blocker for this v1 milestone.

## 6. Native process and memory hygiene

- Run in a disposable child PowerShell process on the hosted Windows runner.
- Keep generated PE and synthetic stack/CONTEXT buffers alive for the full duration of all OS calls.
- Free allocated memory and unload the Sharnou DLL in finally/cleanup paths.
- Do not free memory containing a registered dynamic table before unregistering it; the Sharnou static PE table is owned by the loaded module and disappears only after FreeLibrary.
- A cleanup failure is a failed qualification, not a warning.
- Use no package installation, external assembler/compiler/linker, or user-PC software.
- Capture process exit code and every API return value.

## 7. Minimum OS test matrix

At minimum:
- 166 or more RtlLookupFunctionEntry cases, including at least 18 BeginAddress-1 / EndAddress-1 / exclusive-EndAddress range-boundary cases.
- 147 or more RtlVirtualUnwind cases across the three admitted DLL fixtures.
- At least 54 verified stack-probe instruction-boundary cases in both lookup and virtual-unwind coverage. The raw probe bytes must match the admitted instruction sequence; the test must never use an arbitrary mid-instruction ControlPc.
- At least 12 epilogue cases at the first POP immediately after the LEA stack trim.
- Prologue/body state coverage before and after every PUSH, during the page-probe loop, after SUB RSP, after frame-register establishment, and after parameter-home stores.
- Normal and failure epilogue coverage at LEA, each POP and RET.
- Nonvolatile recovery for saved RBP and each prologue-pushed RBX/RSI/RDI/R12–R15 register.
- Genuine leaf and non-image controls, exact image-base/range identity, and three repeatability pairs: same PE hash and ControlPc with distinct caller/clobber sentinels, pre-call CONTEXT hashes and stack hashes.
- 16-byte alignment checks for every allocated AMD64 CONTEXT and synthetic stack; exact CONTEXT size/offset record; input/output CONTEXT and stack SHA-256; explicit proof that RtlVirtualUnwind leaves stack bytes unchanged.

The floors are tied to the current six-function fixture inventory. Increasing or reducing fixture coverage requires a deliberate, reviewed update to the evidence floors; do not lower a failed run's floor to make it pass.

Each case has a stable ID, ControlPc RVA/VA, exact function-entry triple, pre-call CONTEXT and stack hashes, separate post-call hashes, input register snapshot, explicit synthetic stack-slot layout, expected/actual caller state, establisher-frame result where defined, OS return data, and pass/fail result. Minimums are floors; all generated functions and all admitted operation forms must be covered.

## 8. Separate actual exception-dispatch boundary

RtlVirtualUnwind qualification proves the API can reconstruct a caller context for the tested state. It does not alone prove language-specific SEH handlers, catch semantics, termination handlers, or asynchronous exception propagation.

If a later claim is made that Sharnou code supports Windows structured exception propagation, add a separate controlled exception-dispatch test with a real exception raised while execution is inside a generated Sharnou frame and a host-side handler observing the recovered context. Keep handler flags and language-specific data out of the initial version-1 flags-zero subset until separately implemented.

The absence of language-specific handler metadata must be stated explicitly in the qualification report.

## 9. Acceptance and artifacts

Required deterministic evidence ZIP:
- exact source, test, and workflow commit SHAs;
- Windows runner edition, build, architecture, PowerShell version;
- raw generated PE fixture and SHA-256;
- independent PE verifier report;
- loaded image base and module identity;
- raw .pdata/.xdata parsed entries;
- all RtlLookupFunctionEntry inputs/returns and resolved fields;
- AMD64 CONTEXT size, alignment, and exact register-offset record;
- synthetic stack/CONTEXT input snapshots, saved-slot addresses and sentinel values;
- pre-call and post-call CONTEXT/stack hashes for all RtlVirtualUnwind calls;
- stack-unchanged assertions, precise establisher-frame comparisons in prologue/body, and caller sentinel results;
- process exit code, cleanup results, and per-file SHA-256 manifest.

Minimum result: every mandatory case PASS, zero skips, zero unexplained API failures, and exact-head evidence binding. A static parser PASS or a dynamic test-thunk table is not an OS PASS.

## 10. DLL and REA policy

- The Sharnou-generated DLL under test must have zero PE imports in the EXPORTED-1 profile.
- The Windows test harness calls Kernel32.dll APIs provided by the OS.
- ntdll.dll is not directly imported or copied by this milestone.
- No system DLL is copied, bundled, renamed, replaced or disguised.
- The final report separately counts: Sharnou-shipped DLL files, PE-imported DLL names, and process-loaded OS modules.
- REA is required before copying, adapting, or redistributing external material.

## 11. Normative references

- RtlLookupFunctionEntry: https://learn.microsoft.com/en-us/windows/win32/api/winnt/nf-winnt-rtllookupfunctionentry
- RtlVirtualUnwind: https://learn.microsoft.com/en-us/windows/win32/api/winnt/nf-winnt-rtlvirtualunwind
- AMD64 establisher-frame semantics: https://learn.microsoft.com/en-us/windows/win32/devnotes/rtlvirtualunwind2
- x64 exception handling: https://learn.microsoft.com/en-us/cpp/build/exception-handling-x64
- x64 prolog and epilog: https://learn.microsoft.com/en-us/cpp/build/prolog-and-epilog

**Historical disposition before implementation:** Windows OS qualification contract only. See Section 12 for the executed native OS qualification record.


## 12. Implemented Windows OS qualification and exact-head evidence

**Implementation:** the Windows x64 test harness is implemented in \`Tests/Test-NC3B3EWindowsOSUnwind.ps1\`. It loads actual Sharnou-generated PE32+ DLL fixtures and calls the documented Kernel32 entry points for static table lookup and virtual unwind. It creates committed synthetic stack and AMD64 CONTEXT storage, checks saved caller register values, exercises function/prologue/body/epilogue PCs, verifies genuine leaf exclusion, and releases all mappings/modules in cleanup paths.

The harness parses caller/clobber sentinels from hexadecimal text using \`[Convert]::ToUInt64\`. This avoids PowerShell's signed Int64 interpretation of high-bit hexadecimal literals. The final evidence report checks the 64-bit pointer-size condition using \`[IntPtr]::Size\`.

### 12.1 Previous exact-head run — historical execution, not accepted evidence

**Workflow:** [Run #20 — 47443733757](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47443733757)  
**Exact source head:** `76ffbd504979286e2460ac45b76740447d67a874`  
**Runner:** Windows Server 2025 x64 / PowerShell 7.6 / Python 3.12  
**Observed execution:** SUCCESS; 179 assertions passed, 0 failed; 88 lookup cases and 81 `RtlVirtualUnwind` cases.  
**Artifact:** `nc3b3e-windows-os-unwind-47443733757-attempt-1`; ID `15897628625`; ZIP SHA-256 `f5f4f822e30b35665f4046e699184747654d9f83cf6462943f8ed77caf5640db`.

This was genuine Windows OS API execution against loaded Sharnou-generated PE images. It is retained as historical evidence, but **it is not accepted as final NC.3B.3E qualification**. Audit of the exact report and harness found material proof gaps:

- The fields named `context_sha256` and `stack_sha256` were calculated after `RtlVirtualUnwind`, so they did not identify the API input state. No distinct post-call hashes were captured.
- The report did not prove that the unwinder left the synthetic stack unchanged.
- The establisher-frame output was only range-checked, rather than compared with the exact documented RSP / (FrameRegister - FrameOffset*16) result in prologue/body states.
- The epilogue matrix missed the ControlPc at the first POP immediately after the seven-byte LEA stack trim.
- The lookup matrix did not cover every range's BeginAddress-1, final in-range byte, and exclusive EndAddress with correct adjacent-function ownership.
- The promised same-PE/same-ControlPc repeatability run with independent caller and stack sentinels was not implemented.
- The stack-probe test used a hard-coded `instruction_start + 20` offset. For multiple fixtures that was inside a variable-length CMP instruction, not a valid instruction boundary.
- The input `CONTEXT.Rip` was a fixed code address rather than the actual ControlPc passed to the OS API.
- CONTEXT/stack alignment and the final workflow evidence gate were not sufficiently fail-closed.

The prior 179/0 summary therefore cannot be used as proof of correct Windows virtual unwinding. No NC.3B.3F acceptance may inherit that PASS claim.

### 12.2 Corrected v2 exact-head qualification contract

The corrected implementation is in `Tests/Test-NC3B3EWindowsOSUnwind.ps1`, with evidence contract `Schemas/NC3B/Windows-Unwind-OS-Evidence-v2.schema.json`. The v1 schema remains unchanged as historical evidence.

The v2 Windows run must, on one exact candidate commit:

1. Call the real Windows `RtlLookupFunctionEntry` and `RtlVirtualUnwind` APIs against the loaded candidate PE images; no synthetic dynamic function table may replace the image's static `.pdata`.
2. Record the full pre-call 0x4D0-byte AMD64 CONTEXT hash and 0x40000-byte synthetic stack hash, the input register snapshot, ControlPc RVA/VA, CONTEXT pointer, image SHA-256, saved-slot addresses/values and sentinel variant. Record separate post-call CONTEXT and stack hashes.
3. Require `CONTEXT.Rip == ControlPc`; require exact expected caller RIP/RSP/RBP and all saved nonvolatile registers; require the stack hash to remain unchanged.
4. Compare `EstablisherFrame` exactly to current RSP until the frame register is established; after establishment, compare it to `FrameRegister - (FrameOffset * 16)`, which must equal the current fixed RSP frame base. Do not claim a defined value for epilogue states.
5. Verify the exact emitted 40-byte stack-probe sequence in the raw PE and call the OS APIs only at its nine decoded instruction starts and the recorded end boundary. This removes the previous mid-instruction probe.
6. Exercise all runtime-function range boundaries, including adjacent-range ownership; exercise the first POP immediately after each normal/failure epilogue LEA; retain genuine leaf and non-image controls.
7. Repeat the same body ControlPc on the same PE hash with two independent caller/clobber sentinel variants and distinct pre-call CONTEXT and stack hashes. All three generated DLL fixtures must have a complete repeatability pair.
8. Verify 16-byte alignment for every native CONTEXT and stack allocation, the AMD64 CONTEXT size/offsets, committed stack bounds, all saved-slot bounds, and successful allocation/module cleanup.
9. Enforce at least 166 lookup cases, 147 virtual-unwind cases, 54 instruction-boundary stack-probe cases in both lookup and unwind arrays, 18 range-boundary lookups, 12 first-POP epilogue cases, zero failed assertions/cases, and three independent-sentinel repeatability pairs.
10. Fail the workflow if the evidence file is absent, schema version is not 2, source/workflow SHA differs from the checked-out exact head, any required case is missing/failed, any hash is malformed, the stack changed, or cleanup is incomplete. Upload the evidence and logs even on failure.

The current evidence remains limited to the admitted AMD64 static flags-zero unwind records. It does not establish language-specific exception dispatch, handler/termination-handler behavior, catch semantics, asynchronous exception propagation, or full Windows SEH compatibility. No handler metadata or CHAININFO is enabled. No CPUID or XGETBV instruction is emitted or executed by NC.3B.3E.

**Acceptance rule:** NC.3B.3E is accepted only from an independently inspected successful v2 artifact bound to the exact source head under test. PR #163 remains OPEN / DRAFT / UNMERGED until that proof is produced. NC.3B.3F remains BLOCKED until the corrected NC.3B.3E evidence and all predecessor evidence are independently verified.
