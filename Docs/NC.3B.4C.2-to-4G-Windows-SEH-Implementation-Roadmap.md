# NC.3B.4C.2 through NC.3B.4G — Windows x64 SEH implementation and qualification roadmap

**Status:** C1, C2A, C2B.1 AND C2B.2 ARE EXACT-HEAD WINDOWS-CI-QUALIFIED; C2C IMPLEMENTATION CANDIDATE GENERATED; C2C WINDOWS QUALIFICATION PENDING  
**Repository:** Sharnou/Sharnou-Compiler  
**Current qualified parent:** C2B.2 exact candidate `e124473d9d7402dd977ce30bf5192c56f3125cbd` (the C2C implementation branch starts directly from this qualified head)  
**C1 PR:** [#172](https://github.com/Sharnou/Sharnou-Compiler/pull/172), OPEN / DRAFT / UNMERGED  
**Normative architecture:** [NC.3B.4A](NC.3B.4A-Windows-SEH-Architecture-and-Normative-Specification.md)

This document records the C1-qualified baseline and the remaining staged, independently gated milestones. It does not implement native dispatch, catch transfer, cleanup, exception-object ownership, or cross-module propagation. Each milestone requires its own feature branch, PR, exact-head Windows qualification and evidence review before its successor is eligible.

## 1. Current qualified baseline

### NC.3B.4C.1 — Native personality ABI

**Disposition: WINDOWS CI PASS; PR OPEN / DRAFT / UNMERGED.**

- Exact source/workflow head: `3e7d0217ab40f48404d91a00fcd04c31c10c0e01`.
- Windows exact-head workflow: [run 47464161081](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47464161081), job `145496809248`, SUCCESS.
- C1 report: **41 PASS / 0 FAIL**, `PASS_WINDOWS_NATIVE_SEH_PERSONALITY_ABI`.
- Direct callback invocations: 6; each returned `ExceptionContinueSearch`.
- Four-register ABI probe: 3 cases; RCX/RDX/R8/R9 values and EAX low-DWORD result matched.
- Stack probe: 12 calls; entry RSP alignment and all 32 bytes / four qwords of caller shadow space passed.
- PE export names, raw bytes/RVAs, ownership leaf profiles, no-.pdata leaf status, DLL load/unload, default Flags-0 compatibility and three C1 JSON schemas passed.
- Same-head inherited evidence: B1 46 PASS; B2 74 PASS; B3 32 PASS with 22 adversarial mutations rejected; B4.4 42 PASS and real Windows RtlVirtualUnwind API execution; NC.3B.3F aggregate acceptance passed and no required predecessor workflow step was skipped.
- Artifact ID: `15908777508`; name `nc3b4c1-native-seh-personality-47464161081-attempt-1`; SHA-256 `fc67c60febbf3316a0de961e5e6992867e87043009e927e2a92dc3ff2ad26cd8`.
- C1 report SHA-256: `655787f05a302648ebe410516c049a65b9f0e5250e0af804b9faad7b6c7855f4`.

C1 is a direct function-pointer ABI test only. It did not call RaiseException, RtlDispatchException, a vectored exception API or the OS dispatcher. It did not implement filters, catch transfer, cleanup, exception objects, rethrow, nested exceptions or collided unwind. The C1 profile correctly retains `dispatcher_invocation_enabled=false` and `native_dispatch_enabled=false`. Do not upgrade those claims because C1 passed.

### Qualified predecessor chain

C1's exact-head workflow reran and bound:
- B1 EH/UH encoder integration: 46 PASS.
- B2 SHAR_EH_DATA_V1 serialization: 74 PASS.
- B3 independent raw-PE verifier: 32 PASS / 22 mutation rejections.
- B4.4 native Windows RtlVirtualUnwind handler/HandlerData: 42 PASS.

The complete evidence is in PR #172 and artifact 15908777508. These counts qualify those defined test suites only; they do not imply real dispatch.

## 2. Dependency and change-control rules

1. Chain the implementation branches strictly: C2A from the exact C1 candidate; C2B from qualified C2A; C2C from qualified C2B; C3 from fully qualified C2; C4 from qualified C3; 4D from qualified C4; 4E from qualified 4D; 4F from qualified 4E; 4G from qualified 4F.
2. Do not merge a predecessor merely to make a successor branch. Use the exact qualified predecessor head as the next branch base, keep every PR open/draft/unmerged until its own source and evidence review, and record the exact base SHA in every issue and PR.
3. Every milestone is an implementation plus independent verification plus Windows x64 qualification unit. A successful source-only test, direct callback invocation, RtlVirtualUnwind test or schema check cannot substitute for the required OS dispatch test.
4. Preserve the ordinary no-SEH/Flags-0 PE output byte-for-byte where the milestone does not intentionally change it. Keep the existing B1-B4.4 and NC.3B.3F regression evidence on the same exact final head.
5. Every report binds source SHA = workflow SHA; includes Windows runner identity, required-step outcomes, exact positive/negative totals, raw PE/import-table evidence, artifact inventory and SHA-256. Zero required steps may be skipped.
6. Do not use MSVC, Clang, Visual Studio, MSBuild, CMake, an external assembler/linker, CRT personality, private NTDLL dispatcher exports, or undocumented structures. Preserve the rule that only Sharnou Engine.exe may be downloaded/installed on the user's PC. No external toolchain may be introduced on CI.
7. No CPUID/XGETBV work is part of this chain. No default-branch promotion, release, compiler baseline promotion or broad Windows SEH/C++ compatibility claim is authorized by a milestone pass.

## 2.1 NC.3B.4C.2A - Bind the C1 personality leaf as an approved EHANDLER target

**Tracking:** [Issue #181](https://github.com/Sharnou/Sharnou-Compiler/issues/181)  
**Parent:** exact qualified C1 head `3e7d0217ab40f48404d91a00fcd04c31c10c0e01`.  
**Status:** WINDOWS CI PASS on both exact-head push and PR runs; implementation PR #183 remains OPEN / DRAFT / UNMERGED. C2A unblocks C2B.

### Audit finding

C1 emits `SharnouSehPersonality` as a true native leaf in `ledger.leaf_ranges`; it deliberately has no `RUNTIME_FUNCTION` record. Static review found that the current B1 unwind encoder and the NC.3B.3C PE integrator both resolve HandlerRVA targets only through ordinary `ledger.functions`. They therefore reject this exact C1 personality as the EHANDLER target. Existing B1/B2 handler maps use ordinary function targets, and C1's 41/41 ABI suite did not exercise a handler map. The leaf-target path is unqualified and is a concrete C2 prerequisite gap.

### Required implementation

- Preserve the handler-map owner rule: every function carrying EHANDLER/UHANDLER metadata must be an ordinary owned non-leaf function with its own valid `.pdata` record.
- Extend handler-target resolution to accept exactly one approved native callback leaf in addition to existing ordinary owned function targets: `SharnouSehPersonality`, kind `native_seh_personality_leaf`.
- Require a native-personality manifest bound to the same exact source commit, image kind, .text size and .text SHA-256. Verify the manifest entry's symbol, kind, code start/end, size, RVA, bytes and SHA-256 against the ownership ledger leaf range and the actual raw linked PE .text bytes.
- For the first C2A profile, require the exact C1 leaf bytes `B8 01 00 00 00 C3` (ContinueSearch; RET) and validate that it has no call, stack adjustment or nonvolatile-register save. Do not authorize either ABI/stack probe leaf or arbitrary compiler leafs as callbacks.
- Update both `Stage0/NC3B3BUnwindEncoder.ps1` and `Stage0/NC3B3CPeExceptionIntegrate.ps1`. The final PE integrator must independently re-read and validate final raw .text bytes, HandlerRVA and manifest binding; it must not trust encoder JSON as its authority.
- Update the independent raw-PE verifier `Tests/NC3B4B3IndependentSEHVerifier.py` with an independent implementation and malformed-manifest / altered-byte / bad-RVA / wrong-head / arbitrary-leaf negative cases. Do not import or share the encoder's validator code with the independent verifier.
- Keep the personality leaf out of `.pdata`; do not fabricate a runtime-function entry for a true leaf. Validate that the EHANDLER owner (not the handler leaf) has correct .pdata/.xdata ownership, image bounds and HandlerData location.
- Exercise a zero-scope `SHAR_EH_DATA_V1` payload (exactly 32 bytes) on the owner function. Verify its bytes and read-only, non-executable .xdata placement independently. This does not enable catch or cleanup.
- Preserve no-opt-in/default output bytes and imports; keep `native_dispatch_enabled=false`, filters/catch transfer/cleanup disabled.

### Acceptance

A positive native DLL must contain a real owner `RUNTIME_FUNCTION` with EHANDLER and a HandlerRVA that resolves to the exact approved personality leaf in .text; the leaf itself must remain absent from .pdata. The final raw PE, manifest, ownership ledger, handler map, zero-scope HandlerData and independent verifier must agree byte-for-byte. Negative mutations must reject arbitrary leafs, the ABI/stack probes, absent/stale manifests, mismatched source SHA, altered bytes/RVA/ranges/size and out-of-image targets before load/callback. Run exact-head Windows qualification and rerun C1, B1-B4.4 and NC.3B.3F regressions on the same head; retain SHA-256-bound evidence with no required skips.

C2A does not call RaiseException or prove OS dispatch. No catch, cleanup, exception-object lifetime, rethrow or production dispatch claim is permitted.

## 2.2 NC.3B.4C.2B — Same-frame RaiseException generation and execution (two mandatory subgates)

**Tracking:** aggregate [Issue #182](https://github.com/Sharnou/Sharnou-Compiler/issues/182); implementation subgates [#184](https://github.com/Sharnou/Sharnou-Compiler/issues/184) and [#185](https://github.com/Sharnou/Sharnou-Compiler/issues/185).  
**Parent:** exact C2A-qualified source head `3f3112b69435d232c84e55b25928dd5063d5de3b`.  
**Status:** C2B.1 PASSED; C2B.2 is the next executable subgate. C2B is not complete until both pass.

### 2.2.1 C2B.1 — Compiler-owned RaiseException import/callsite emission

**Implementation PR:** [#187](https://github.com/Sharnou/Sharnou-Compiler/pull/187), OPEN / DRAFT / UNMERGED.  
**Exact source/workflow head:** `4b9093dc5c9b6c096efc8e2faf7bc2d1b7b7151a`, branch `nc/nc-3b-4c-2b1-raiseexception-import`.  
**Qualification:** push [47479818851](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47479818851) SUCCESS; pull request [47479825887](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47479825887) SUCCESS. Both exact-head Windows Server 2025 AMD64 workflows completed all 31 required steps, with no failures or skipped gates.

The Sharnou compiler now has a strictly opt-in test-only lowering bound to exactly one exported EHANDLER owner and the manifest-bound C1 personality. It emits one imported API, `KERNEL32.dll!RaiseException`, and no generic import-library subsystem. The test independently parses the final PE Import Directory, ILT, IAT, import-by-name record, raw call bytes, owner .pdata/.xdata, stack alignment, shadow space and local envelope/vector. Mutations to the DLL identity, ILT, IAT and API name are rejected; the ordinary no-import DLL profile remains unchanged.

**Exact evidence:**
- C2B.1 emitter suite: **23 PASS / 0 FAIL** on each run.
- Final DLL: 4,608 bytes; SHA-256 `04b0b40b0c4512a7725a7498f8fbadfbd199dba4b994f26ecf46aaabd4cd8ab2`.
- Callsite RVA `0x10D7`; bytes `FF 15 A3 1F 00 00`; IAT RVA `0x3080`; EHANDLER HandlerRVA `0x1100`.
- Push artifact [15915726370](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47479818851/artifacts/15915726370), SHA-256 `534638e4eb909da077736d369a4fee8cdaa28a1c7081412313cca0129007acd5`.
- PR artifact [15915249047](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47479825887/artifacts/15915249047), SHA-256 `d8caf7ff5e94460ee0f2082d4b741bdab9cddd0113e446f0718f274a15bd66e1`.
- The final DLL and evidence report were extracted from both independent artifacts; the DLL SHA and 23/23 evidence payload match byte-for-byte.

**Hard boundary:** C2B.1 emits and verifies the callsite; it does not load or execute the DLL, call RaiseException, observe a first-chance event, enter the OS dispatcher/personality, select a catch, transfer control or execute cleanup. All dispatch/catch/cleanup/CPUID/XGETBV flags remain false.

### 2.2.2 C2B.2 — Load/resolve/execute the generated raise and observe the original exception

**Tracking:** [Issue #185](https://github.com/Sharnou/Sharnou-Compiler).  
**Qualified exact source/workflow head:** `e124473d9d7402dd977ce30bf5192c56f3125cbd`.  
**Implementation PR:** [#188](https://github.com/Sharnou/Sharnou-Compiler/pull/188), OPEN / DRAFT / UNMERGED.  
**Status:** COMPLETE — EXACT-HEAD WINDOWS-QUALIFIED.

Both independent Windows Server 2025 AMD64 workflows passed on the same exact head:

- Push [47484592346](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47484592346): 34/34 successful steps; zero failed and zero skipped steps; C2B.2 assertions 15 PASS / 0 FAIL.
- Pull request [47484596248](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47484596248): 34/34 successful steps; zero failed and zero skipped steps; C2B.2 assertions 15 PASS / 0 FAIL.

The exact-head evidence archives were downloaded and independently hash-checked:

- Push artifact ID `15917611970`, ZIP SHA-256 `b4c62b0718815c5ade422f0437a06edc9dc9354318b23e3ce27be6e544632041`; embedded evidence SHA-256 `605236b7ab6fc8adfe5f2b8c2a59b1c0455605cb96e88e25cef37e6a99a7a626`.
- PR artifact ID `15918146218`, ZIP SHA-256 `961072c17be1ecec3ac0d86ac12f5f92a64483f8ca2ed6b4b32d8b8ffc04851b`; embedded evidence SHA-256 `8834e402524e8338aae67c78395f500cd5ef11b0bc369a6b0134bce3c9efea10`.

Both embedded reports are schema-valid and bind source/workflow SHA to `e124473d9d7402dd977ce30bf5192c56f3125cbd`. The tests prove the actual loaded C2B.1 owner export and RaiseException IAT, native-worker first-/last-chance `0xE0530001` notifications, child-local SENV envelope, forwarding of both original exception events with `DBG_EXCEPTION_NOT_HANDLED`, child exit and parent survival.

**Scope limit:** C2B.2 proves RaiseException execution and original exception observation. It does not prove EHANDLER entry. `handler_entry_observed=false`, dispatcher/native dispatch disabled, catch transfer disabled, cleanup disabled, and CPUID/XGETBV unexecuted. The evidence and acceptance record are preserved in issue #185 and PR #188.

## 3. NC.3B.4C.2C — Prove Windows frame-based dispatch enters the Sharnou EHANDLER

**Tracking:** [Issue #173](https://github.com/Sharnou/Sharnou-Compiler/issues/173)  
**Prerequisites:** C2A (#181), C2B.1 (#184) and C2B.2 (#185) have each passed independent exact-head Windows qualification. Immediate C2B.2 implementation parent is `e124473d9d7402dd977ce30bf5192c56f3125cbd`.  
**Purpose:** prove that a real software exception causes Windows to invoke the generated image's EHANDLER personality. Catch transfer is explicitly out of scope.

### Current implementation candidate — 2026-12-05

**Branch:** `nc/nc-3b-4c-2c-windows-handler-entry-int3`.  
**Immediate parent:** exact C2B.2 qualified SHA `e124473d9d7402dd977ce30bf5192c56f3125cbd`.  
**Implementation PR:** not yet opened at this roadmap update.  
**Qualification:** NOT YET WINDOWS-QUALIFIED. The C2C harness, parser gate, closed evidence schema, Python exact-head validator, Windows workflow and this protocol document are being generated. No C2C Windows native test result is claimed.

The current candidate provides:

- Independent PE32+ AMD64 admission for .text/.idata/.pdata/.xdata, the single RaiseException import, the owner RUNTIME_FUNCTION, UNWIND_INFO version/flags, EHANDLER HandlerRVA and zero-scope 32-byte SHAR_EH_DATA, cross-checked against the native manifest, ledger, unwind manifest and PE link map.
- A C2B.1 base-image case and a separately compiled recursive owner fixture whose compiler-ledger call graph proves one owner-to-owner self-call edge.
- A parent debugger that identifies the exact loaded DLL path/base, computes `LoadedImageBase + HandlerRVA`, validates six loaded bytes against the raw PE, and writes INT3 to child memory only. It restores the original MOV byte, single-steps the handler leaf, verifies EAX=1 / `ExceptionContinueSearch`, and re-arms the breakpoint only for the remaining recursive frame.
- Three child scenarios: no-raise control (0 entries), single owner frame (1 entry), and two simultaneously active recursive owner frames (2 entries).
- A closed JSON evidence schema, Python exact-head/predecessor validator, PowerShell parser gate, Windows Server 2025 AMD64 exact-head push/PR workflow, and this qualification protocol.

The candidate is deliberately not a catch-transfer implementation. It records test-fixture dispatcher/native entry enabled, while production dispatch, catch transfer, UHANDLER cleanup, CPUID and XGETBV remain disabled. Only a same-final-SHA Windows push/PR pass with zero skipped required steps and hash-inspected evidence can move C2C to QUALIFIED and authorize C3.


### Implementation

- Add a C2C-only opt-in breakpoint instrumentation profile on top of C2A and C2B. Keep the C1 direct ABI test intact and continue testing it as a predecessor.
- Invoke the C2B-generated RaiseException export while its generated Sharnou EHANDLER owner frame remains active. Use the 4A controlled software-exception contract: application code `0xE0530001`, noncontinuable flag, three bounded ULONG_PTR information arguments, ABI tag `0x534841524E4F5531`, test-only child-local envelope pointer and generation cookie. The C2 envelope is diagnostic scaffolding only; it is not the production 4D object. Parent-side P/Invoke is not an acceptable substitute.
- The C2 personality still returns only `ExceptionContinueSearch`. It must not select a catch, initiate unwind, run cleanup, or retain pointers to OS-owned structures.
- Preferred proof mechanism: a test-only breakpoint instruction at the generated personality entry, followed by the exact C1 ContinueSearch return. Launch the child fixture under a parent debugger using documented Windows debug-process/event APIs. Pass the original application exception through with DBG_EXCEPTION_NOT_HANDLED so Windows performs frame search. When the C2 personality-entry breakpoint arrives, verify its exception address equals loaded image base + the independently parsed personality RVA, then consume only that breakpoint with DBG_CONTINUE so the generated personality resumes after INT 3 and returns ContinueSearch. Record the later last-chance/unhandled event and child exit. Filter process-start/loader breakpoints and unrelated events by event code, thread and exact address. Never mark the original RaiseException event handled. This proves the OS entered the generated frame-based handler without manually calling it or substituting VEH.
- The breakpoint leaf is strictly test-only and must be absent from the production/default personality profile. It must preserve the same register/stack leaf constraints and use exact raw-byte ownership checks.
- Use a child process so the deliberately ContinueSearch/unhandled path cannot terminate the main test runner. The child owns the local test-envelope address. The parent obtains the expected DLL base from debug/load events rather than assuming a preferred image base.
- Do not parse DispatcherContext using a private layout. If C2 does not need its fields, it must not dereference them. Use Windows SDK-defined layouts only where necessary.

### Required tests

1. No-exception control: zero personality-entry breakpoint events.
2. One RaiseException: exactly the expected handler-entry event count and exact handler RVA.
3. Multiple active Sharnou frames: deterministic event count/order consistent with the Windows frame search.
4. Capture original exception code, flags, parameter count, ABI tag and generation token at the controlled raise site.
5. Distinguish loader breakpoints, test handler breakpoints and the original software exception; preserve all event codes, addresses, first/second-chance state and ContinueDebugEvent results.
6. Capture child process termination/exit status; prove parent test harness remains healthy.
7. Verify the generated PE exception directory, EHANDLER bits, HandlerRVA, SHAR_EH_DATA extent, DLL identity and actual RaiseException import from raw final PE bytes.
8. Confirm the event address belongs to the loaded Sharnou image and exactly matches the independently parsed RVA.
9. Prove no direct function-pointer call to the personality participates in the dispatch case.
10. Re-run C1 and B1-B4.4 on the same exact head.

### Acceptance

A separate Windows exact-head push and pull_request qualification, both bound to the final candidate SHA; all required jobs/steps succeed; the dispatch trace, debug-event transcript, process status, PE/import inventory and evidence archive are retained and hash-verified. C2 may set `native_dispatch_enabled=true` only inside its isolated test fixture/profile. It must not enable catch transfer, cleanup, production runtime support or compiler-baseline promotion.

## 4. NC.3B.4C.3 — Catch target selection and Windows-mediated unwind transfer

**Tracking:** [Issue #174](https://github.com/Sharnou/Sharnou-Compiler/issues/174)  
**Prerequisite:** C2A, C2B.1 and C2B.2 exact-head PASS plus C2C debugger-proven OS personality entry PASS.  
**Purpose:** select the correct catch activation and transfer control through the documented Windows unwind mechanism.

### API-selection gate

Microsoft Learn currently documents both [RtlUnwind](https://learn.microsoft.com/en-us/windows/win32/api/winnt/nf-winnt-rtlunwind) and [RtlUnwindEx](https://learn.microsoft.com/en-us/windows/win32/api/winnt/nf-winnt-rtlunwindex) as APIs declared through winnt.h and listed with Kernel32.lib / Kernel32.dll. RtlUnwindEx additionally takes a CONTEXT and unwind history table. This is a candidate documented route, not a substitute for inspecting what Sharnou actually emits.

Before selecting either API:
- inspect the pinned Windows SDK declaration, signature, parameter semantics and x64 calling convention;
- implement the minimum Sharnou-owned import/call sequence;
- build the actual PE32+ test DLL/EXE;
- parse the final Import Directory and record the imported DLL and exact symbol/ordinal;
- resolve and call it on the supported Windows runner;
- reject direct NTDLL dispatch imports, undocumented exports, implicit CRT dependencies or any mismatch between approved and actual import table.

The final linked executable's import table—not source annotations, documentation alone or a guessed forwarder—determines the result. If the API is not actually present through the approved documented Kernel32 surface on a supported runner, stop and revise the design rather than substituting an undocumented export.

### Implementation

- Resolve the selected scope, owning RUNTIME_FUNCTION, active EstablisherFrame, catch handler RVA and target IP with checked image-relative arithmetic and independent owner validation.
- Initiate the nonlocal transfer through the approved documented Windows mechanism. Do not patch CONTEXT.Rip, skip call frames, synthesize a private dispatcher context, guess saved return addresses or create a parallel stack walker.
- Define a minimal catch-entry machine ABI, but leave exception-object ownership/reference acquisition to 4D.
- Preserve the exception record, target frame, target IP, return value and any required CONTEXT semantics according to the selected API.
- The Windows dispatcher must perform unwind over every frame between the raising frame and selected target. C4 independently proves UHANDLER cleanup execution.

### Required tests

- Innermost eligible catch selected; outer catch used only when inner scopes do not match.
- Exact target-frame identity and catch-entry RIP/TargetIp.
- Caller nonvolatile registers, RSP, stack alignment, shadow-space discipline and defined return value.
- Frames below, at and above the selected target boundary.
- No-match/unhandled path and invalid target frame/IP.
- Cross-image, non-executable, wrong-owner, out-of-range and stale target rejection before transfer.
- Final PE import-table exact match and runtime symbol resolution.
- Debug trace proves OS handler invocation; no manually called personality can satisfy the case.
- Re-run C1, C2, B1-B4.4 and NC.3B.3F on the same final head.

### Acceptance

A separate PR stacked on the qualified C2 head; exact-head Windows x64 run(s); actual import table and API resolution evidence; target-frame/catch-entry/stack/register trace; all predecessor gates pass; artifact manifest/digests retained. No cleanup-exactly-once, typed-catch, object-lifetime or cross-module claim belongs to C3.

## 5. NC.3B.4C.4 — UHANDLER termination and exactly-once cleanup

**Tracking:** [Issue #175](https://github.com/Sharnou/Sharnou-Compiler/issues/175)  
**Prerequisite:** C3 exact-head Windows target-transfer PASS.  
**Purpose:** prove real Windows invocation of UHANDLER termination callbacks during OS-mediated unwind.

### Contract

- Determine search/unwind phase from validated Windows SDK exception state and documented callback contract. Never infer phase from ControlPc alone.
- Search examines catch scopes but does not execute cleanup.
- Unwind executes only cleanup scopes that the selected transfer exits.
- Ordering: descending lexical depth (inner before outer), then descending sibling Order (reverse construction order).
- Each scope activation has an explicit exactly-once guard/state. OS re-entry, repeated observation or error paths must not run cleanup twice.
- A catch scope is not cleanup; cleanup cannot claim a search.
- Normal-return destruction remains ordinary generated control flow. UHANDLER is not normal-exit cleanup.
- Preserve the borrowed exception-object policy; release/transfer ownership remains 4D.

### Required Windows tests

1. Real RaiseException, C2 OS dispatch and C3 target transfer.
2. Three or more nested cleanup scopes; exact inner-to-outer trace.
3. Siblings unwind in reverse construction order.
4. Verify only exited scopes run; target-frame boundary is explicit and tested.
5. Catch scopes do not run as cleanup; no cleanup runs during search.
6. Each exited scope executes once; duplicates, invalid order/state and re-entry are rejected or terminate fail-closed.
7. Cleanup callback exceptions do not resume a partially unwound stack.
8. Raw PE UHANDLER bits, HandlerRVA, HandlerData and independent SHAR_EH_DATA parsing agree.
9. Separate normal-return cleanup controls execute once without exception dispatch.
10. C1-C3, B1-B4.4 and aggregate predecessors rerun on the same final head.

### Acceptance

Exact-head Windows evidence contains ordered per-scope entry/exit counts, raw PE bytes, independent verification, child exit status and a hash-bound trace. Every required cleanup occurs exactly once in the specified order. No typed-catch, exception-object lifetime or cross-DLL claim is inferred.

## 6. NC.3B.4D — Exception object, ownership, catch lifetime and rethrow

**Tracking:** [Issue #176](https://github.com/Sharnou/Sharnou-Compiler/issues/176)  
**Prerequisite:** C4 exact-head qualification.

### Contract to freeze before runtime implementation

- Define a fixed-width, versioned exception-envelope header: magic/version/header size/total size/flags/runtime ABI version/type identity/generation cookie/reference state or count/payload offset/payload length/reserved-zero fields.
- Publish a closed schema and deterministic byte-level golden vectors before generating code. Establish alignment and checked offset arithmetic; no pointer fields inside the serialized envelope.
- Keep the process-local pointer in EXCEPTION_INFORMATION as a token only. Validate tag, generation, allocation extent, header, ABI version and state before dereference.
- Distinguish OS-borrowed EXCEPTION_RECORD/CONTEXT from Sharnou-owned exception references.
- Specify the initial raising reference, search-time borrow, catch-entry acquisition, normal catch release and rethrow transfer/retention rules.
- The same logical object and generation survive rethrow; no premature release, new identity substitution, double acquire or double free.
- Define allocation failure, malformed token, stale generation, unhandled terminal path, runtime shutdown and cleanup failure semantics.
- Use a documented atomic/refcount mechanism without hidden CRT helpers; check the emitted import table if any OS helper is used.
- Exception object payloads cannot refer to code/data in a module that has been unloaded.

### Required tests

- Independent envelope parser/verifier and model-based refcount state machine.
- Raise -> select -> catch -> normal release; rethrow same identity/generation; unhandled exception terminal release.
- Fault injection at every allocation/acquire/release transition, especially catch-reference acquisition.
- Null, unaligned, stale, forged, out-of-range and cross-generation pointers; bad magic/version/size/ABI/type/state; integer overflow; zero/oversized payload; refcount underflow/overflow.
- Exact allocation/free and acquire/release balance; no leak, use-after-free or double free over repeated runs.
- Same-process lifecycle stress and deterministic trace comparison.
- Nested logical raise/rethrow cases must not imply support for Windows ExceptionNestedException or ExceptionCollidedUnwind dispositions. Those remain unsupported unless 4A is separately revised and qualified.
- Re-run every predecessor gate on the same exact head.

### Acceptance

Closed schema + golden vectors + independent verifier + exact-head Windows lifecycle/fault-injection tests + hash-bound memory/lifetime traces. 4D does not authorize cross-DLL, cross-thread or cross-process transport.

## 7. NC.3B.4E — Typed catch matching and nested lexical scopes

**Tracking:** [Issue #177](https://github.com/Sharnou/Sharnou-Compiler/issues/177)  
**Prerequisite:** qualified 4D object identity and C4 cleanup semantics.

### Contract

- Freeze canonical runtime type identity and matching rules. Type names alone are not adequate identity.
- Keep SHAR_EH_DATA_V1 half-open ranges, ownership, parent-before-child topology, lexical depth and unique sibling Order.
- Search is deterministic: descending lexical depth, then ascending sibling Order.
- Catch-all is explicit and participates at its defined order; no implicit fallback ordering.
- Filters use a closed SHARNOU_FILTER_RESULT enum, are deterministic/bounded/nonblocking/side-effect-free, and cannot throw a second exception, perform I/O or retain OS context pointers.
- Type matching/search is separate from cleanup; C4 cleanup order remains unchanged.
- No language inheritance, covariance or implicit conversion until a separately versioned type-system contract is accepted.

### Required tests

- Exact type, non-match, catch-all fallback and unmatched propagation.
- Nested parent/child regions, equal-depth sibling clauses, shadowing and deterministic ordering.
- Filter called only for eligible protected intervals, in exact order; invalid filter RVA/result rejected.
- Duplicate/unknown type IDs and malformed type descriptors rejected.
- Differential comparison against an independently implemented reference scope resolver.
- No catch body during unwind and no cleanup during search.
- Re-run C1-C4, 4D and all inherited predecessors on the same exact head.

### Acceptance

Separate PR, closed schema and independent resolver, adversarial scope/type mutation tests, exact-head native Windows dispatch evidence, all predecessor reruns and digest-bound report. Cross-module propagation is not part of 4E.

## 8. NC.3B.4F — Cross-module propagation within one Sharnou runtime ABI

**Tracking:** [Issue #178](https://github.com/Sharnou/Sharnou-Compiler/issues/178)  
**Prerequisite:** 4E type matching and 4D object lifetime qualified.

### Contract

- Define exact runtime EH ABI major/minor compatibility and immutable runtime identity.
- Validate each participating module's PE identity, image bounds, exception manifest, handler-data version, runtime ABI and loaded base before handler entry.
- Bind every handler/filter/cleanup range to its owning loaded image. Rebase only image-relative RVAs using the actual loaded module base.
- Add a module lease/pin model. A module cannot unload while any active frame, exception object, callback, catch or code/data reference can reach that module.
- Reject unknown or incompatible runtime versions before foreign handler execution.
- No raw function pointer may outlive its module lease.
- Keep scope same-process and same-thread for v1; cross-thread/cross-process transport stays disabled.
- Unload succeeds only after all frame leases, handler references and exception references drain.

### Required Windows tests

- Two independently generated Sharnou DLLs with identical approved ABI version: raise in module A, frame search and catch in module B, required unwind/cleanup.
- Mismatched major/minor/profile rejected before executing foreign handler/filter/cleanup.
- FreeLibrary attempt with active frame, pending exception, catch reference or callback lease is rejected/deferred.
- Unload after all leases/references drain; repeat load at a different base and validate RVA rebasing.
- Forged manifest, duplicate module identity, wrong owner, out-of-image handler/data and stale module-generation rejection.
- Actual imports/exports, loaded module handles, image bases, unload order and no unexpected NTDLL/CRT import.
- Full C1-C4/4D/4E and predecessor regressions on the same final head.

### Acceptance

Exact-head Windows multi-DLL qualification and retained PE/import/manifest/module-lease/lifetime evidence, SHA-256 inventory and no skipped prerequisite. No mixed ABI, cross-thread or cross-process exceptions.

## 9. NC.3B.4G — Security, mutation, stress and full regression closure

**Tracking:** [Issue #179](https://github.com/Sharnou/Sharnou-Compiler/issues/179)  
**Prerequisite:** C1-C4 and 4D-4F independently qualified.  
**Purpose:** aggregate adversarial and production-readiness gate; not a substitute for any predecessor.

### Adversarial surfaces

- PE headers, section permissions, exception directory, .pdata ordering/alignment/ranges, .xdata versions/flags/code-count/padding.
- HandlerRVA, handler-data bounds, section characteristics, SHAR_EH_DATA header and every scope field.
- Arithmetic overflow, truncation, oversized payload, >4096 scopes, >1 MiB data, trailing bytes/reserved bits.
- Owner/function range mismatch, bad half-open intervals, malformed parent graph/depth/order, non-executable filter/handler, invalid kind/flags/disposition.
- Malformed exception code/tag/argument count, null/unaligned/out-of-range/stale envelope, invalid type ID, refcount overflow/underflow, duplicate cleanup, filter/cleanup exception escape, ABI mismatch and module-unload race.
- Verify malformed inputs are rejected before any handler/filter/cleanup/catch target executes. Mutated PE files are parser/verifier inputs only and must never be loaded or executed.

### Bounded stress and fuzzing

- Deterministic seeded mutation/fuzz corpus, per-case timeout, child-process containment, crash capture and minimized reproducible seeds.
- Repeated nested catch/rethrow lifecycle, object allocation/release, cleanup trace, multi-DLL load/unload and base-address rebasing.
- Bounded concurrent non-exception operations only. Cross-thread exception propagation remains disabled.
- Record iteration counts, seeds, process exit codes, timeouts, crash dumps, memory/object balances and trace digests. No unbounded fuzz execution in required CI.

### Frozen regression integration

- Pin original test scripts and fixture tree by exact blob/tree hashes; never silently regenerate or adapt a frozen baseline.
- The accepted M1-M6 83-case suite must be present and byte-verified on the G branch before claiming frozen-83 parity. If absent, G is BLOCKED for that requirement.
- Preserve and run the currently qualified Stage 7A, R2.6/R2.7, NC.3A/NC.3B, C1-C4 and 4D-4F tests on the same exact head.
- Report historical, pre-existing and newly introduced failures separately; zero unexplained regression drift is required.

### Acceptance

One final Windows x64 exact-head workflow binds source/workflow SHA, Windows runner, all predecessor outcomes, exact test counts, artifact inventory, PE/import tables, mutation/fuzz corpus, runtime/debug/cleanup/object/module traces and SHA-256. Zero required skips; zero unexplained failures; all mutations have specified expected decisions; independent artifact verifier passes. G remains BLOCKED if a predecessor is unqualified or the 83-case frozen suite is missing.

G does not itself authorize merge, default-branch promotion, release or compiler-baseline replacement. Those require separate review and explicit authorization.

## 10. Global definition of done

The NC.3B.4 C1-G chain is complete only when all of the following are true:
- Each milestone has its own exact-parent branch and independently reviewed PR.
- Every native dispatch/transfer/cleanup/lifetime claim is supported by genuine Windows x64 execution evidence, not a mock or direct callback call.
- Windows SDK declarations, import-table contents, loaded module identities and raw PE bytes have been independently inspected.
- SHAR_EH_DATA, exception-envelope and module-lifetime schemas are closed, versioned and independently checked.
- All malformed inputs fail closed before unsafe callback/target execution.
- Cleanup and reference ownership are exactly-once and leak/double-free safe under the declared v1 model.
- Cross-module propagation is restricted to exact compatible Sharnou runtime versions with module lifetime protection.
- The exact frozen regressions and all predecessor gates pass on one final source/workflow head.
- No unsupported features are claimed: C++ EH interop, ARM64, kernel-mode, VEH substitution, dynamic function tables, CHAININFO, split function ranges, hardware fault translation, nested/collided OS dispositions, cross-thread or cross-process propagation.

## 11. Current status and next executable action

| Milestone | Status | Tracking |
|---|---|---|
| 4A | Architecture/normative specification PR is open/draft; no separate 4A workflow status is asserted in this roadmap | [PR #167](https://github.com/Sharnou/Sharnou-Compiler/pull/167) |
| 4B.1 | Windows CI qualified in C1 same-head workflow, 46 PASS | [PR #168](https://github.com/Sharnou/Sharnou-Compiler/pull/168) |
| 4B.2 | Windows CI qualified in C1 same-head workflow, 74 PASS | [PR #169](https://github.com/Sharnou/Sharnou-Compiler/pull/169) |
| 4B.3 | Windows CI qualified in C1 same-head workflow, 32 PASS / 22 mutations rejected | [PR #170](https://github.com/Sharnou/Sharnou-Compiler/pull/170) |
| 4B.4 | Windows CI qualified in C1 same-head workflow, 42 PASS | [PR #171](https://github.com/Sharnou/Sharnou-Compiler/pull/171) |
| 4C.1 | WINDOWS CI PASS 41/41; open/draft PR | [PR #172](https://github.com/Sharnou/Sharnou-Compiler/pull/172) |
| 4C.2A | WINDOWS CI PASS — 21/21 C2A assertions and 57/57 independent B3 verification on both exact-head runs; candidate [PR #183](https://github.com/Sharnou/Sharnou-Compiler/pull/183) remains OPEN / DRAFT / UNMERGED | [Issue #181](https://github.com/Sharnou/Sharnou-Compiler/issues/181) |
| 4C.2B.1 | WINDOWS CI PASS — 23/23 emitter tests on both exact-head Windows runs; final DLL hash `04b0b40b0c4512a7725a7498f8fbadfbd199dba4b994f26ecf46aaabd4cd8ab2`; [PR #187](https://github.com/Sharnou/Sharnou-Compiler/pull/187) OPEN / DRAFT / UNMERGED | [Issue #184](https://github.com/Sharnou/Sharnou-Compiler/issues/184) |
| 4C.2B.2 | COMPLETE — exact-head Windows push/PR both SUCCESS on `e124473d9d7402dd977ce30bf5192c56f3125cbd`; 15/15 assertions each, zero failures/skips; PR #188 OPEN / DRAFT / UNMERGED | [Issue #185](https://github.com/Sharnou/Sharnou-Compiler/issues/185) |
| 4C.2B complete | COMPLETE — C2B.1 and C2B.2 independently exact-head Windows-qualified | [Issue #182](https://github.com/Sharnou/Sharnou-Compiler/issues/182) |
| 4C.2C | COMPLETE — exact-head Windows push/PR PASS on `2035d416bc5997175ad9a6f126fd1832d0db5dd9`; 36/36 steps each, HandlerRVA entry + MOV/RET dispatcher return proved for single and recursive frames; [PR #189](https://github.com/Sharnou/Sharnou-Compiler/pull/189) remains OPEN / DRAFT / UNMERGED | [Issue #173](https://github.com/Sharnou/Sharnou-Compiler/issues/173) |
| 4C.2 complete | COMPLETE — C2A, C2B.1, C2B.2 and C2C independently exact-head Windows-qualified | [Issue #182](https://github.com/Sharnou/Sharnou-Compiler/issues/182) |
| 4C.3.0 | IMPLEMENTED CANDIDATE; exact-head Windows qualification PENDING after SDK declaration-variant correction; API/import and live IAT must pass before C3.1 | [Issue #190](https://github.com/Sharnou/Sharnou-Compiler/issues/190) |
| 4C.3.1 | BLOCKED ON C3.0; deterministic current-frame catch selection only, no transfer | [Issue #191](https://github.com/Sharnou/Sharnou-Compiler/issues/191) |
| 4C.3.2 | BLOCKED ON C3.0 + C3.1; actual OS-mediated transfer only after both qualify | [Issue #192](https://github.com/Sharnou/Sharnou-Compiler/issues/192) |
| 4C.3.3 | BLOCKED ON C3.2; end-to-end Windows qualification | [Issue #193](https://github.com/Sharnou/Sharnou-Compiler/issues/193) |
| 4C.4 | BLOCKED ON C3 | [Issue #175](https://github.com/Sharnou/Sharnou-Compiler/issues/175) |
| 4D | BLOCKED ON C4 | [Issue #176](https://github.com/Sharnou/Sharnou-Compiler/issues/176) |
| 4E | BLOCKED ON 4D | [Issue #177](https://github.com/Sharnou/Sharnou-Compiler/issues/177) |
| 4F | BLOCKED ON 4E | [Issue #178](https://github.com/Sharnou/Sharnou-Compiler/issues/178) |
| 4G | BLOCKED ON 4F and frozen-regression availability | [Issue #179](https://github.com/Sharnou/Sharnou-Compiler/issues/179) |

**Next executable target: NC.3B.4C.3.0 — Windows API and PE Import Admission (#190).** C2C is complete/qualified on `2035d416bc5997175ad9a6f126fd1832d0db5dd9`; push [47517434501](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47517434501) and pull_request [47517439013](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47517439013) passed 36/36 steps each with zero failures/skips. C3.0 must finish the corrected SDK declaration parser, prove the actual `KERNEL32.dll!RtlUnwindEx` import plus live loader-resolved IAT, preserve the C2B.1 one-import and default no-import profiles, reject at least 20 mutations, pass the closed schema/independent raw-PE validator, and pass exact-head push/PR on the same final SHA with zero skips. Then inspect and hash both artifact archives before authorizing C3.1 #191. Catch selection is a separate C3.1 gate; OS-mediated transfer is forbidden until C3.0 and C3.1 are both qualified.

- [C2B.2 test protocol and qualification boundary](NC.3B.4C.2B.2-Windows-RaiseException-Debugger-Qualification.md)
- [C2C Windows HandlerRVA entry protocol and qualification boundary](NC.3B.4C.2C-Windows-HandlerEntry-Qualification.md)

## 12. Microsoft platform references

- [x64 exception handling](https://learn.microsoft.com/en-us/cpp/build/exception-handling-x64) — language-handler callback, search/unwind behavior and .pdata/.xdata contract.
- [RtlUnwind](https://learn.microsoft.com/en-us/windows/win32/api/winnt/nf-winnt-rtlunwind) — documented target-frame/target-IP unwind API; requirements list Kernel32.dll / Kernel32.lib.
- [RtlUnwindEx](https://learn.microsoft.com/en-us/windows/win32/api/winnt/nf-winnt-rtlunwindex) — documented context-aware unwind API; requirements list Kernel32.dll / Kernel32.lib.
- [RaiseException](https://learn.microsoft.com/en-us/windows/win32/api/errhandlingapi/nf-errhandlingapi-raiseexception) — controlled software-exception transport for the first dispatch fixture.
- [Debugger Exception Handling](https://learn.microsoft.com/en-us/windows/win32/debug/debugger-exception-handling) — first-chance/last-chance debugger notifications and passing exceptions to the OS.
- [WaitForDebugEvent](https://learn.microsoft.com/en-us/windows/win32/api/debugapi/nf-debugapi-waitfordebugevent) and [ContinueDebugEvent](https://learn.microsoft.com/en-us/windows/win32/api/debugapi/nf-debugapi-continuedebugevent) — documented event observation and continuation status.

The exact Windows SDK contract and final generated PE import table take precedence over inferred declarations. A documentation page is not proof that the compiler emitted or resolved the intended import.


- [C3.0 SDK and `RtlUnwindEx` PE import admission protocol](NC.3B.4C.3.0-RtlUnwindEx-SDK-and-Import-Admission.md)

## Current engineering status — 2026-12-05 — C3.0 accepted; C3.1 authorized

C3.0 (#190) is COMPLETE / EXACT-HEAD WINDOWS-QUALIFIED on source/workflow SHA `db0732c287f7739007eaa447ae27bef44b52fe9`, directly based on qualified C2C parent `2035d416bc5997175ad9a6f126fd1832d0db5dd9`.

Exact-head Windows Server 2025 AMD64 push run [47527833733](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47527833733) and pull_request run [47527838882](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47527838882) both completed SUCCESS with 40/40 successful steps, zero failures and zero skips. Both downloaded evidence archives were independently inspected; each closed-schema report validates, binds the same exact head, and records 47 PASS / 0 FAIL plus 27 malformed-import rejection cases.

- Push artifact #15935991779: ZIP SHA-256 `15709394754a0ff5eeb1c43bfd60e09957353fc82d9c87062759b45d47251408`; embedded evidence SHA-256 `df528d2e7c2b5fbf39bf6b8a0fb90ad6c5ea1298e84d0d0a7de0cc11498a2aaa`.
- PR artifact #15935802235: ZIP SHA-256 `527af3dc46e2420e4807531e57568ba381e46cfeb1273f7e26a8900582ca98cb`; embedded evidence SHA-256 `75fa8fad2a44fe15ac869d822879ee33888e7e916477f3165a60b764a490a19c`.
- Final PE SHA-256: `bca9d8cab297d22261854c9e0f34627003a4571b900beefe33d55d200c23298c`.
- Windows SDK: `10.0.26100.0`; winnt.h SHA-256: `797b974b2c95697bcb28a4c1d7ca33d9b0be602b4e0b28118fb1edf770d82d21`.
- Raw PE: exactly one `KERNEL32.dll` descriptor and exactly the named imports `RaiseException` and `RtlUnwindEx`; import directory 40 bytes; IAT directory 24 bytes; matching ILT/IAT entries and terminators; writable/non-executable `.idata`. Live loaded IAT slots equal the corresponding Kernel32 `GetProcAddress` exports. The C2B.1 one-import profile and default no-opt-in import-free deterministic DLL remain preserved.

C3.0 did **not** invoke `RtlUnwindEx`, select a catch, mutate `CONTEXT`, transfer control, execute cleanup, or enable CPUID/XGETBV. This is API/import admission only.

**Next executable target: C3.1 (#191)**, authorized on the implementation branch `nc/nc-3b-4c-3-1-catch-scope-selection`, whose base is the exact qualified C3.0 head above. C3.1 may implement only deterministic, side-effect-free `SHAR_EH_DATA_V1` catch-scope selection/validation for the current personality frame using the callback's actual `EstablisherFrame`. It must not invoke `RtlUnwindEx`, mutate `CONTEXT`, execute catch code, transfer control, run cleanup, own an exception object, or execute CPUID/XGETBV. No local match returns `ExceptionContinueSearch`; Windows, not a Sharnou stack scan, searches outer frames.

C3.2 (#192) remains blocked until C3.1 independently passes same-final-SHA Windows push/PR qualification with no required skips and inspected/hash-bound artifacts. C3.3 (#193), C4 and 4D–4G remain sequentially gated. C3.0 PR #190 remains OPEN / DRAFT / UNMERGED; no merge/default-branch promotion/release occurred.
