# NC.3B.4C.3.1 to C3.4 — Next Engineering Milestones

Maintained: 2026-12-05 (Africa/Cairo)
Repository: Sharnou/Sharnou-Compiler
Qualified prerequisite: C3.0 Windows API/import admission at db0732c287f7739007eaa447ae27bef44b52fe9f
Corrective C3.1 candidate: PR #195, based on failed exact head 360e2a1ace01a08e47730f908b22ed53f6ee513a
Decision: C3.1 NOT QUALIFIED. C3.2 NO-GO until independent exact-head C3.1 acceptance.

## 1. Immediate C3.1 repair and qualification

### C3.1-R1 — Correct the Windows callback CONTEXT contract

Remove the invalid pointer-equality assumption between the EHANDLER callback's third argument (R8 PCONTEXT) and DISPATCHER_CONTEXT.ContextRecord. These are separately specified references; their addresses and contents must be independently observed, not assumed to alias. Capture each pointer, validate non-nullness, AMD64 16-byte alignment, bounded 1,232-byte extent and successful exact ReadProcessMemory; compute before/after SHA-256 for both and prove neither changes during selection. Record whether the pointers alias as diagnostic evidence only.

Do not relax ImageBase, EstablisherFrame/RDX, LanguageHandler, FunctionEntry, HandlerData, SDK layout, .pdata/.xdata, import/IAT, sidecar or PE checks. Keep the strict parser and deterministic selector unchanged.

State: corrective source patch is staged for exact-head Windows qualification; C3.1 remains incomplete.

### C3.1-R2 — Execute active-frame catch selection

On the real Windows Server 2025 AMD64 callback, prove that ControlPc resolves to the active owner function, HandlerData equals the exact PE-derived SHAR_EH_DATA_V1 bytes, and all lengths/owner bounds/section permissions/pointer arithmetic are checked. Exercise malformed, truncated, oversized, invalid-parent, unsupported-kind, filter-bearing, nonzero-flag, out-of-range and duplicate-sibling-order mutations. Select only CATCH scopes whose half-open protected interval contains ControlPc; exclude CLEANUP. Choose maximum lexical depth then minimum sibling Order among siblings with the same parent; reject ambiguous metadata. Require exactly one matching ownership-ledger function and one .pdata RUNTIME_FUNCTION for the selected handler. Expected fixture result: CatchSiblingLow, scope index 2. TargetFrame and TargetIp remain diagnostic candidates only.

### C3.1-R3 — Independent exact-head acceptance

C3.1 passes only when the Windows push and pull-request workflows both succeed on the same final source SHA, all required inherited gates execute and pass with no required skips, the closed JSON Schema and independent raw-PE/.pdata/.xdata/SDK/selector validator pass on that SHA, and both evidence artifacts are inspected and SHA-256-bound to that exact head. The report must keep every disabled flag false. C3.0 PASS, syntax PASS, or a parser-only run is not C3.1 acceptance.

Until R3 is accepted, C3.2 remains blocked.

## 2. C3.2 — OS-mediated catch transfer (blocked)

C3.2 is a new authorization boundary. It may begin only after C3.1-R3 passes and the evidence is reviewed.

### C3.2-A — Transfer-request contract (no API invocation)

Specify and independently validate a closed transfer request built only from qualified callback evidence: borrowed original EXCEPTION_RECORD pointer and lifetime; actual EstablisherFrame as the only target-frame source; selected same-image, ledger-backed catch entry as the target-IP source; exact SDK RtlUnwindEx prototype and argument provenance; optional ContextRecord and unwind-history pointer semantics; Win64 calling convention, stack alignment and shadow space; success/non-return and failure behavior; one active frame; and explicit rejection of guessed frames, cross-image targets and owner-range escapes. No invocation, context write, catch body, cleanup or exception-object ownership is permitted in A.

### C3.2-B — Minimal test-only OS transfer

Only after C3.2-A independently passes, add a separately opted-in isolated Windows test. Use a single active target frame and minimal catch-entry observer. RtlUnwindEx is the only permitted transfer mechanism. No SetThreadContext, debugger register editing, stack patching, synthetic return-address manipulation or direct personality call. Keep cleanup disabled: the fixture must contain no UNW_FLAG_UHANDLER and no cleanup routine Windows could invoke. The original exception record is borrowed only; no construction, destruction, release or retained ownership. No rethrow or nested-exception semantics.

The OS necessarily owns the control-state transition performed by RtlUnwindEx. Distinguish this OS-mediated transition from direct compiler/debugger CONTEXT writes. Direct CONTEXT mutation and SetThreadContext remain prohibited.

### C3.2-C — Exact Windows transfer qualification

Require exact-head Windows push and PR workflows, live target-frame and catch-entry observation, deterministic isolated child outcome, import/callsite provenance, PE/unwind validation and independent evidence validation. Record OS-invoked unwind routines; require zero cleanup callbacks and zero exception-object lifecycle actions. Fail closed on wrong frame/IP/image, malformed metadata, unexpected handler, duplicate transfer or nondeterministic child termination.

C3.2 acceptance authorizes only the explicitly qualified minimal one-frame test transfer; it does not authorize production dispatch.

## 3. Later dependent milestones (not authorized)

### C3.3 — Cleanup and unwind-handler semantics

After C3.2 acceptance, qualify termination-handler ordering, nested frames, collided unwind, exactly-once cleanup, abnormal termination, reentrancy and cleanup failure. Require proofs against skipped and duplicate cleanup.

### C3.4 — Exception-object lifecycle and rethrow

After C3.3, specify allocation, ownership, lifetime, destruction, nested/rethrow semantics, propagation and failure cleanup. The original OS EXCEPTION_RECORD remains borrowed and must never be treated as a Sharnou-owned exception object.

### C3.5 — Production dispatch integration

Only after C3.1-C3.4 independently pass, integrate search, transfer, cleanup and lifecycle state machines. Require multi-frame, nested-exception, cross-module, recursion, thread-teardown, stack-exhaustion and process-shutdown coverage. A single-frame test does not imply production readiness.

## 4. Independent processor-feature track

CPUID and XGETBV are not prerequisites for C3.1 or minimal SEH transfer. Keep both NO-GO / NOT EXECUTED. A future processor-feature milestone requires separate architecture authority, OS feature-state gating, ABI-safe leaf wrappers, adversarial inputs and independent Windows evidence.

## 5. Frozen disabled-boundary table

| Capability | Current C3.1 | C3.2 minimal test | Later gate |
|---|---|---|---|
| RtlUnwindEx invocation | Disabled | Only after C3.1 and C3.2-A | Production after C3.5 |
| Direct CONTEXT writes / SetThreadContext | Disabled | Remain disabled; OS owns transfer | Prohibited |
| Catch transfer/body | Disabled | Minimal isolated observer only | Production after C3.5 |
| Cleanup execution | Disabled | Disabled; no UHANDLER fixture | C3.3 |
| Exception-object lifecycle | Disabled | Disabled; borrowed original record only | C3.4 |
| CPUID / XGETBV | NO-GO | NO-GO | Separate processor-feature gate |

Acceptance invariant: no successor milestone is accepted merely because it was generated, implemented or compiled. Every gate requires independent exact-head Windows qualification and independently validated evidence.
