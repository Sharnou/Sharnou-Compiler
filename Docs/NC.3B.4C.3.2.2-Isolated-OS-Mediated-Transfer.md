# NC.3B.4C.3.2.2 — Isolated OS-Mediated Transfer Invocation

**Specification status:** GENERATED; C3.2.2 is the sole newly authorized implementation milestone.
**Implementation status:** NOT STARTED. **Acceptance:** PENDING.
**Accepted parent:** f13e39bbc45b272ff319cdba20853cae8811b5b2 (C3.2.1 accepted exact head).
**Predecessor:** PR #197 remains OPEN / DRAFT / UNMERGED.

## 1. Purpose

Implement and qualify exactly one real, OS-mediated RtlUnwindEx invocation in a disposable, isolated Windows AMD64 test process, using live callback values and the six-argument ABI contract proved by C3.2.1. Demonstrate that Windows performs the bounded non-local transfer to a dedicated compiler-owned test landing point. This is a test-only runtime experiment, not production exception dispatch or general C++/SEH compatibility.

## 2. Immutable ancestry and branch policy

- Implement on a dedicated child branch directly from accepted C3.2.1 SHA f13e39bbc45b272ff319cdba20853cae8811b5b2.
- Do not branch from PR #197's qualification-base branch, default branch, or stale historical C3.2 branch.
- Do not merge PR #197 to establish ancestry; keep it open/draft/unmerged.
- Bind source, workflow, executable, DLL, manifest, reports and sidecars to exact candidate source/workflow SHA.
- Independently verify C3.2.1 ancestry before implementation.
- Preserve all accepted C3.2.1 source and evidence unchanged.

## 3. Authorized implementation scope

C3.2.2 may implement only:

1. A separately named, explicit opt-in test mode that emits/builds an isolated Windows AMD64 fixture.
2. One real call through the verified, loader-resolved KERNEL32.dll!RtlUnwindEx IAT entry, using this exact Windows x64 argument map:
   - RCX: validated live EstablisherFrame as TargetFrame.
   - RDX: validated same-image, uniquely owned test landing entry as TargetIp.
   - R8: current callback's borrowed ExceptionRecord.
   - R9: fixed opaque test ReturnValue sentinel.
   - [RSP+0x20]: current callback's third argument, R8 PCONTEXT ContextRecord.
   - [RSP+0x28]: NULL HistoryTable.
3. Exactly one deterministic controlled transfer in a disposable child process.
4. A dedicated compiler-owned landing sentinel that records bounded test-owned state proving destination entry and expected post-transfer conditions; it must not invoke general runtime dispatch.
5. A parent supervisor with timeout, child identity, exit-status capture, and explicit classification of success, crash, timeout, missing/duplicate landing, unexpected return, or malformed output.
6. Closed manifest/evidence schema binding callback invocation, frame/IP, argument provenance, import/IAT/callsite, landing ownership, child identity and disposition.
7. Negative tests proving invalid/stale callback data, wrong frame/IP, non-owned target, wrong context source, non-null HistoryTable, ABI permutation, altered IAT/callsite, repeat invocation and forbidden flags cannot reach the API call.

All native code must be emitted by Sharnou and linked by the repository-approved Sharnou toolchain. No MSVC, Clang, Visual Studio, MSBuild, external assembler/linker, CRT personality or substitute compiler.

## 4. Required runtime sequence

1. Start a disposable child with uniquely identified process and thread.
2. Raise only the existing controlled test exception and enter the already-qualified EHANDLER observer path.
3. At the established observation point, capture the actual callback arguments and C3.1 selected catch candidate. Borrowed OS pointers may be used only within their valid callback lifetime.
4. Revalidate same-invocation binding immediately before the call. TargetFrame must equal the current EstablisherFrame. TargetIp must be the exact approved landing entry with proven image, executable-range and ownership constraints.
5. Invoke the actual relocated KERNEL32!RtlUnwindEx IAT slot exactly once from the intended native callback frame, using the six-argument mapping above.
6. Observe only the dedicated landing sentinel. Prove exact destination entry and exclude stale callback, alternate thread, fall-through and unrelated execution.
7. Return bounded status to the supervisor and terminate the child normally. The harness must not assume the API returns normally or rely on post-call code executing.

## 5. Hard prohibitions

The following remain disabled and outside C3.2.2:

- Production exception dispatch, general-purpose dispatch enablement, or default-path integration.
- UHANDLER, cleanup, destructor, finalizer or cleanup-chain execution.
- Exception-object allocation, construction, ownership, destruction, rethrow, reference counting or lifecycle management.
- Filters, nested exception semantics, collided unwind, cross-module propagation or general language-level catch semantics.
- Harness/debugger mutation of borrowed CONTEXT before the API call; no SetThreadContext or manual RIP/RSP rewrite.
- CPUID, XGETBV, private/undocumented NTDLL dispatcher exports or undocumented dispatcher structures.
- Invocation of the C3.2.1 ABI marker owner export.
- Use or dereference of OS-owned callback pointers after callback lifetime ends.
- Any production runtime or ordinary compiler output invoking RtlUnwindEx as a side effect of this milestone.

Use a fixture with no cleanup scopes. If the compiler cannot prove the destination does not enter cleanup code, stop and report BLOCKED; do not widen scope.

## 6. Required deliverables

- Stage0/NC3B4C322RtlUnwindExTransfer.ps1 — opt-in fixture generation/callsite integration.
- Tests/Test-NC3B4C322RtlUnwindExTransfer.ps1 — Windows child-process invocation and supervisor.
- Tests/Validate-NC3B4C322RtlUnwindExTransfer.py — independent raw-PE/evidence verifier.
- Tests/Validate-NC3B4C322PowerShellSyntax.ps1 — parse-only syntax gate.
- Schemas/NC3B/NC3B4C322-RtlUnwindEx-Transfer-Evidence-v1.schema.json — closed schema.
- Docs/NC.3B.4C.3.2.2-Isolated-OS-Mediated-Transfer.md — implementation and qualification record.
- .github/workflows/nc3b4c322-windows-rtlunwindex-transfer.yml — exact-head Windows qualification.
- Update the parent roadmap and AI session/issue state on the implementation branch only.

Do not create a reusable exception-dispatch API, public compiler switch, production runtime component or user-facing exception feature.

## 7. Verification matrix

### Static compiler and PE verification

- Verify exact C3.2.1 ancestry and source SHA = workflow SHA.
- Verify genuine PE32+ AMD64 output emitted by Sharnou.
- Independently parse raw import descriptors, ILT/IAT, hint/name records, relocations, section permissions, call bytes and IAT displacement.
- Verify the expected Windows import only; reject delay-load, ordinal ambiguity, duplicate descriptors, stale slots, thunk substitution and unexpected imports.
- Verify raw callsite bytes, exact register/stack argument mapping, 16-byte call-site alignment, 32-byte shadow space and two stack arguments.
- Verify landing RVA maps to exactly one executable owned function and is not a cleanup/UHANDLER entry.
- Verify the C3.2.1 marker owner export is not invoked and every prohibited feature remains disabled.
- Preserve and rerun all inherited C3.2.1 checks.

### Windows runtime verification

- Run on Windows Server 2025 AMD64.
- Prove one positive controlled transfer and exactly one landing-sentinel entry.
- Verify callback/process/thread identity, invocation ID, frame, target IP, record/context provenance and API argument capture.
- Include negative preconditions that must stop before the API call.
- Include timeout, crash, abnormal exit, missing/duplicate sentinel, unexpected fall-through and corrupted-report supervisor cases.
- Parent must remain alive and classify each child outcome. No required workflow step may be skipped or masked by continue-on-error.

### Evidence

Record exact source/workflow/parent SHAs; runner OS/build/architecture; tool versions; executable/DLL/manifest/schema/verifier SHA-256; raw import/IAT/callsite/landing bytes; process/thread/callback identities; exact positive/negative inventory; supervisor disposition; child exit code; landing count; timeout status; and explicit false flags for every prohibited feature. Reject unknown, omitted, duplicate or unvalidated fields.

Push and pull-request workflows must independently qualify the same exact candidate SHA. Download both artifacts, inspect every required entry, recompute ZIP and member SHA-256, and verify report identity agreement before acceptance.

## 8. Acceptance gate

C3.2.2 is accepted only when:

1. Its implementation branch is a direct descendant of accepted C3.2.1 SHA.
2. Push and PR Windows Server 2025 AMD64 runs both pass on the same exact SHA with zero failed/skipped required steps.
3. Both artifacts are downloaded, ZIP hashes recomputed, contents inspected and member hashes verified.
4. The independent verifier validates final PE and evidence without importing implementation validation code.
5. The controlled OS-mediated transfer reaches the exact approved landing once, without cleanup or forbidden feature execution.
6. All inherited C3.2.1 tests pass on the exact C3.2.2 head.
7. All negative profiles are rejected before the API call and supervisor failure modes are correctly classified.
8. PR/session state records exact SHA, artifact IDs, ZIP/report hashes, totals and explicit acceptance.

A workflow pass, source implementation, static callsite, API import or schema pass alone is not acceptance.

## 9. Mandatory stop conditions

Stop and mark BLOCKED if live callback values are unavailable; target frame/IP safety or ownership cannot be proven; target can enter cleanup; documented API contract cannot be reconciled with emitted ABI; invocation is unbounded/unclassifiable; any negative precondition reaches the call; an unapproved toolchain is needed; inherited qualification regresses; or push/PR evidence cannot bind to one exact SHA. Record the blocker and minimal repair; do not weaken gates.

## 10. Successor roadmap — planning only

These milestones are generated as a dependency plan, not authorized for implementation until C3.2.2 is accepted and a separate authorization is given.

### C3.2.3 — Independent transfer-state and evidence verification

- Independently replay the C3.2.2 artifacts and verify transfer destination, process/thread identity, single-entry sentinel, exit/termination classification and absence of cleanup.
- Recompute PE callsite/import/IAT/ownership evidence from raw bytes in a separate verifier.
- Add cross-run consistency and adversarial evidence substitution/replay tests.
- Require exact-head Windows push and PR qualification on the same SHA, artifact download/inspection and SHA-256 verification; do not trust C3.2.2 self-report alone.

### C3.2.4 — C3.2 sequence closure and authorization review

- Reconcile C3.2.1/C3.2.2 evidence, schemas, ancestry, import boundaries, disabled flags and discrepancy register.
- Freeze accepted source/workflow SHA and publish a hash-bound evidence manifest (not a claim of identity signature).
- Determine whether the bounded test transfer justifies a separate C3.3 design proposal.
- Require zero unresolved critical discrepancies and explicit user authorization before C3.3 implementation. No production dispatch, cleanup, exception-object lifecycle, CPUID or XGETBV.

## 11. Current status

- C3.2.1: ACCEPTED at f13e39bbc45b272ff319cdba20853cae8811b5b2.
- C3.2.2: GENERATED / AUTHORIZED TO IMPLEMENT / NOT STARTED / NOT QUALIFIED.
- C3.2.3 and C3.2.4: GENERATED PLANNING ONLY / NOT AUTHORIZED.
- Production exception dispatch, cleanup, exception-object lifecycle, CPUID and XGETBV: DISABLED / OUT OF SCOPE.

## 12. Mandatory implementation audit amendment — continuation and callback ABI gates

This amendment supersedes any interpretation of the earlier landing-point and 48-byte call-area text that would permit an API call before the following proofs exist.

### 12.1 TargetIp must be a proven continuation for TargetFrame

The C3.2.1 evidence establishes that the selected HandlerBeginRva is a uniquely owned executable function entry. It does not, by itself, establish that this entry is a valid continuation for the selected TargetFrame or that its post-unwind stack state matches the destination's entry contract. Microsoft's API documentation defines TargetIp as the continuation address of the unwind and TargetFrame as the target call frame.

Before invocation, the C3.2.2 implementation must prove the exact continuation instruction, its target-frame relationship, instruction-boundary identity, expected RSP and register state, return/termination contract, and absence of cleanup/UHANDLER entry. Same-image membership, executable permission, and an ordinary ownership/.pdata match are necessary but not sufficient. The selected C3.1 handler entry remains a candidate until this proof is independently accepted.

### 12.2 The C3.2.1 48-byte reservation is not a callback-entry template

C3.2.1's 48-byte (0x30) call area was proven from a compiler-owned function body with RSP mod 16 = 0. Do not transplant that sequence into a raw PEXCEPTION_ROUTINE callback entry. A direct callback implementation must independently establish legal stack alignment and reserve the shadow/stack argument area plus any required padding; alternatively, tail-transfer to a compiler-owned nonleaf helper with legal prologue/epilogue and verified .pdata/.xdata. In either design, independently verify the final raw callsite alignment and the six actual argument locations.

### 12.3 Current implementation status

The accepted C3.2.1 personality remains return-only (or the C3.1 observer trap), and its RtlUnwindEx path remains a non-executed marker/import probe. C3.2.2 must introduce a distinct opt-in runtime invocation path without changing the C3.1/default personality behavior. Until sections 12.1 and 12.2 are closed, no RtlUnwindEx invocation is permitted, even in the disposable child.
