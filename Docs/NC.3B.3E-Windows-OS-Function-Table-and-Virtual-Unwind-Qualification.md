# NC.3B.3E — Windows OS Function-Table and Virtual-Unwind Qualification

**Status:** IMPLEMENTED / EXACT-HEAD WINDOWS OS QUALIFICATION PASS / LANGUAGE-SPECIFIC SEH DISPATCH NOT QUALIFIED  
**Parent:** NC.3B.3D independent PE unwind verifier  
**Qualified verifier baseline:** NC.3B.3D exact-head Windows parser qualification 45/45, incorporated into the NC.3B.3E run below  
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

**Historical disposition before implementation:** Windows OS qualification contract only. See Section 12 for the executed native OS qualification record.


## 12. Implemented Windows OS qualification and exact-head evidence

**Implementation:** the Windows x64 test harness is implemented in \`Tests/Test-NC3B3EWindowsOSUnwind.ps1\`. It loads actual Sharnou-generated PE32+ DLL fixtures and calls the documented Kernel32 entry points for static table lookup and virtual unwind. It creates committed synthetic stack and AMD64 CONTEXT storage, checks saved caller register values, exercises function/prologue/body/epilogue PCs, verifies genuine leaf exclusion, and releases all mappings/modules in cleanup paths.

The harness parses caller/clobber sentinels from hexadecimal text using \`[Convert]::ToUInt64\`. This avoids PowerShell's signed Int64 interpretation of high-bit hexadecimal literals. The final evidence report checks the 64-bit pointer-size condition using \`[IntPtr]::Size\`.

### 12.1 Final exact-head Windows run

**Workflow:** [Run #13 — 47443037491](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47443037491)  
**Exact source head:** \`1f616fd16dcabecf711612074a19dafa6dfdffd3\`  
**Runner:** Windows x64 / PowerShell 7 / Python 3.12  
**Conclusion:** SUCCESS. All 21 job/post-job steps completed; zero failed steps and zero skipped steps. Exact-head binding succeeded.

Windows OS qualification result:
- **179 passed, 0 failed.**
- **88** static lookup case assertions recorded by the report.
- **81** \`RtlVirtualUnwind\` synthetic-context cases passed.
- Static function-table lookup passed for encoder DLL, RBX-preservation DLL, and multi-page stack-probe DLL.
- Prologue/body control PCs and legal normal/failure epilogue boundaries were covered.
- The harness confirmed that the two genuine leaf controls do not resolve to static runtime-function entries.
- The non-image control PC returned no fabricated/static function-table entry.
- Synthetic allocations were released, and all generated modules were unloaded.

The same exact-head workflow also ran the independent NC.3B.3D PE-byte verifier and every inherited regression step successfully. Key suite results:

| Suite | Result |
|---|---:|
| NC.3B.3C PE exception-directory positive/mutation suite | 64 passed / 0 failed |
| NC.3B.3C independent PE verifier mutation suite | 42 passed / 0 failed |
| NC.3B.3A function ownership | 57 passed / 0 failed / 0 skipped |
| NC.3B.3D independent PE unwind verifier | 45 passed / 0 failed; 10 positive fixtures, 34 mutations |
| NC.3B.1 stack probe | 4 / 4 |
| NC.3B.2 RBX ABI and caller sentinel | 12 / 12 |
| NC.3B.3E Windows OS unwind | 179 passed / 0 failed |
| NC.3A contract | 62 / 62 |
| R2.6 | 170 / 170 |
| R2.7.1–R2.7.10 | 158 / 158 |
| Stage 7A | 23 / 23 |
| PE32+ DLL export profile | 26 / 26 |
| Native DLL host invocation | 33 / 33 |
| Win64 string pointer/length ABI | 11 / 11 |

**Evidence artifact:** \`nc3b3e-windows-os-unwind-47443037491-attempt-1\`  
Artifact ID: \`15897298965\` · Size: \`289,027\` bytes · ZIP SHA-256: \`fd46648e14d9a0ae3b6ee796207c292ca95aa18ef16621a4752798027f95cef9\`.

### 12.2 Acceptance boundary

**NC.3B.3E Windows OS function-table lookup and virtual-unwind qualification: PASS** at exact source head \`1f616fd16dcabecf711612074a19dafa6dfdffd3\`.

This evidence establishes OS recognition and virtual-unwind behavior for the admitted static flags-zero unwind records and the exercised prologue/body/epilogue states. It does **not** establish language-specific exception dispatch, handler/termination-handler behavior, catch semantics, asynchronous exception propagation, or full SEH compatibility. No handler metadata or CHAININFO is enabled.

No CPUID or XGETBV instruction was emitted or executed. The generated DLL remains no-import. The harness uses OS-provided Kernel32 APIs; no Windows DLL binary was copied, bundled, renamed, or replaced.

PR #163 remains OPEN / DRAFT / UNMERGED pending review. The next acceptance step is to bind this exact evidence into NC.3B.3F and confirm all predecessor heads and artifacts without weakening any predecessor gate.

