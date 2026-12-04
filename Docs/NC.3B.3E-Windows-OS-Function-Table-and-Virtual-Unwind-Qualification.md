# NC.3B.3E — Windows OS Function-Table and Virtual-Unwind Qualification

**Status:** WINDOWS QUALIFICATION CONTRACT / NOT RUN / NOT QUALIFIED  
**Parent:** NC.3B.3D independent PE unwind verifier  
**Baseline:** NC.3B.3D current candidate head 688161f6089f3ff14702efdf1eaef42f73c2369a  
**Platform:** Windows x64, existing pre-provisioned GitHub-hosted runner  
**OS APIs:** Kernel32.dll documented exports only; no direct ntdll.dll import.

## 1. Objective

Prove that Windows can find and interpret static unwind metadata in an actual Sharnou-generated PE32+ image. A PE parser PASS is necessary but not sufficient. The test must query the loaded image's registered static function table with RtlLookupFunctionEntry and invoke the operating system's RtlVirtualUnwind against controlled x64 CONTEXT and stack-memory states.

This milestone qualifies Windows table lookup and virtual unwinding for the admitted Sharnou prologue/body/epilogue forms. It does not add language-specific exception handlers or claim complete structured-exception interoperability unless the additional dispatch test in Section 9 also passes.

## 2. Exact OS API boundary

The PowerShell 5.1 x64 harness may dynamically declare these documented Kernel32.dll APIs:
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
- Query a PC immediately before BeginAddress and at EndAddress as negative controls.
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

Each context must represent the machine state that would exist at that instruction boundary. The expected restored context is calculated independently from the actual emitted instruction sequence, not copied from the encoder's own metadata report.

### 5.3 Epilogue-state matrix

Use the legal Windows x64 epilogue sequence established by NC.3B.3A:
- LEA RSP, [RBP + SubAllocationBytes - 0xF0] to trim the local allocation and position RSP at the saved-register push area;
- zero or more permitted nonvolatile POP instructions;
- RET.

The current Stage0 emitter's historic MOV RSP,RBP; POP RBP; RET sequence is not accepted as a legal x64 epilogue form. NC.3B.3A must replace it with a documented LEA form, and NC.3B.3E must prove OS epilogue recognition at every instruction boundary.

Construct contexts at:
- first epilogue instruction before LEA executes;
- immediately after LEA (RSP now points at the last saved nonvolatile push);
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
- 8 positive and negative RtlLookupFunctionEntry probes.
- 8 RtlVirtualUnwind caller RIP/RSP/RBP assertions.
- 6 prologue phase contexts.
- 4 epilogue phase contexts.
- 4 nonvolatile register state tests covering saved RBP and any prologue-pushed RBX/RSI/RDI/R12–R15.
- 2 genuine leaf controls.
- 2 image-base/range identity checks.
- 2 repeatability runs using the same PE hash and independent synthetic stack sentinels.

Each case has a stable ID, ControlPc RVA, function-entry triple, CONTEXT input hash, stack-memory hash, expected caller state, actual caller state, OS return data, and pass/fail result. Minimums are floors; all generated functions and all admitted operation forms must be covered.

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
- CONTEXT layout/offset self-test;
- synthetic stack layout, values, and hashes;
- all RtlVirtualUnwind inputs/outputs and sentinel assertions;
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
- x64 exception handling: https://learn.microsoft.com/en-us/cpp/build/exception-handling-x64
- x64 prolog and epilog: https://learn.microsoft.com/en-us/cpp/build/prolog-and-epilog

**Disposition:** Windows OS qualification contract only. No Windows OS API test has been run for Sharnou-generated static .pdata/.xdata images.
