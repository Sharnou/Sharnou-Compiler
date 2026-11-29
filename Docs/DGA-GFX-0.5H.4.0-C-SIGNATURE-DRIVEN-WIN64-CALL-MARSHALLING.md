# DGA-GFX-0.5H.4.0-C — Signature-Driven Win64 Call Marshalling

**Parent milestone:** H.4.0-B, draft PR #60  
**Parent exact head:** `50f2503a6fb0c368b60b6c76ae99808cf16f129f`  
**Parent Windows run:** [46233908168](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46233908168)  
**Tracking:** H.4.0 issue #58  
**Branch:** `devagent-gfx-h4-0c-signature-driven-marshalling-20261129`  
**Status:** IMPLEMENTATION STARTED / WINDOWS QUALIFICATION PENDING

## 1. Objective

Replace call-site-authored Win64 argument-register setup with a single compiler-owned, signature-driven call-lowering pipeline. For every supported direct call, the compiler must derive argument classification, register assignment, stack placement, frame size, alignment, shadow space, and return-value handling from the callee's validated function signature and typed argument expressions.

This milestone closes the known H.4.0-B gap: its candidate call helper handles outgoing stack arguments, but call sites still manually prepare RCX, RDX, R8 and R9. H.4.0-C must remove that split responsibility. A call is either fully lowered from its signature or rejected before PE emission; no partially lowered call is permitted.

## 3. Implementation snapshot — first code-bearing increment

The initial implementation is now present on the H.4.0-C branch:

- Compiler source commit: `715c34cc44363f2379754ed6ba26f43ded9f8528`.
- The function-header scan creates a canonical versioned signature object with AMD64 / Microsoft x64 convention, ordered parameter descriptors, and return metadata.
- The supported source-language function type is currently signed `i32` only. This is explicit: the existing grammar has untyped parameter names and the current parser binds them to the existing `Integer` type. This commit does not invent or silently accept new type syntax.
- `Get-Win64CallPlan` validates the signature and returns an explicit register/stack placement plan, minimum 32-byte shadow space, stack-argument byte count, aligned frame size, and return metadata.
- `Emit-Win64GeneratedCall` evaluates direct-call arguments once from left to right, stages them in caller-owned frame slots, and applies the generated plan for RCX/RDX/R8/R9 and arguments five onward.
- The direct Sharnou-function AST path now delegates to this emitter instead of containing its own inline register/stack lowering.
- A Windows-native fixture and runner exercise arities 0, 1, 2, 3, 4, 5, 6, 8, 12 and 16, asymmetric argument values, nested calls, runtime return values, and wrong-arity rejection before PE emission.

**Important remaining scope:** this code-bearing increment covers generated Sharnou-to-Sharnou direct calls using the presently supported signed-i32 type. Existing standard-library intrinsic and handwritten native-IAT call sites still contain API-specific register setup; they have not yet been migrated to the same typed planner. The manifest-backed imported API types are not yet represented in this source-language signature model. Therefore H.4.0-C is in progress, not complete. The current Windows workflow run on the exact branch head must pass before claiming qualification.

## 2. Entry gate: H.4.0-B exact-head qualification

The parent run is completed and successful:

- Run: [46233908168](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46233908168)
- Exact head: `50f2503a6fb0c368b60b6c76ae99808cf16f129f`
- Branch: `devagent-gfx-h4-0b-abi-source-transplant-20261129`
- Workflow conclusion: SUCCESS; one Windows job, all steps completed successfully.
- New stack-probe/unwind suite: **6 passed, 0 failed**.
- New native runtime ABI suite: **PASS**, including runtime argument values, nested higher-arity calls, eight nonvolatile-register sentinels, live RSP alignment, string/memory intrinsics, and higher-arity Win32 API probes.
- The inherited H.1/H.2/H.3 and DGA-GFX regression steps also passed in this run.

The Windows log confirms that the candidate compiler generated PE32+ executables, and the candidate PE verifier accepted their structure, including .pdata/.xdata and stack probing. No failing step was found.

**Interpretation boundary:** this proves the tests that actually ran on this exact head. It does not prove signature-driven imported-call register marshalling, OS `RtlVirtualUnwind` behavior, baseline archive provenance, or H.4 native imports. H.4.0-B remains an open draft PR and is not merged or ABI-accepted.

## 3. ABI contract

Target: Windows x64 / AMD64, Microsoft x64 calling convention.

For the currently supported integer/pointer scalar class:

| Argument ordinal | Required location |
|---|---|
| 1 | RCX |
| 2 | RDX |
| 3 | R8 |
| 4 | R9 |
| 5+ | Caller stack, beginning at [entry RSP + 0x28] for the callee (return address + 32-byte home area precede it) |

The caller must reserve at least 32 bytes of shadow/home space for every call. The call-site RSP must satisfy the Windows x64 16-byte alignment rule immediately before CALL. Any additional outgoing stack-argument area and alignment padding must be computed from the signature and current frame state, not handwritten per call.

The implementation must distinguish caller-side RSP offsets from callee-entry RSP/RBP offsets explicitly. Tests must pin the exact interpretation to prevent off-by-eight and shadow-space errors.

### 3.1 Required type classification

Build a canonical ABI classifier over resolved Sharnou types. At minimum, the classifier must explicitly handle:

- signed and unsigned 8-, 16-, 32- and 64-bit integer values, where supported by the current language type system;
- pointer-sized values and null/pointer expressions;
- the existing supported string/reference representation, with ownership and lifetime semantics unchanged;
- supported return widths and sign/zero extension rules.

Do not infer signedness from a literal's current bit pattern. Signedness and width come from the declared/resolved type. Reject implicit narrowing, unsupported coercions and ambiguous conversions.

Floating-point/vector registers, variadic calls, callbacks/function pointers, aggregates/by-value structures, vector types, and hidden structure-return pointers are OUT OF SCOPE unless the current language and ABI implementation can prove a complete, tested classification. Until then, reject them with source-located diagnostics before code generation.

## 4. Compiler architecture requirements

Implement one shared call-lowering path used by generated Sharnou functions and imported native functions. The path should have these conceptual stages:

1. **Resolve target:** bind the call to a known function/import declaration; reject unknown or ambiguous targets.
2. **Validate arity:** require exact parameter count for non-variadic signatures.
3. **Type-check arguments:** validate each expression against the corresponding parameter type and explicit conversion rules.
4. **Classify signature:** produce immutable per-parameter ABI descriptors (type, width, signedness, register/stack class, ordinal, extension rule).
5. **Evaluate arguments:** preserve language-defined left-to-right evaluation exactly once. Do not reevaluate side-effecting expressions while marshalling.
6. **Stage values:** preserve earlier evaluated values when later argument expressions may clobber scratch registers. Use compiler-owned temporary slots or a rigorously proven allocation plan.
7. **Plan frame:** compute shadow space, stack argument bytes, padding, spills and required alignment with checked arithmetic.
8. **Emit placement:** load the first four eligible scalar arguments into RCX/RDX/R8/R9; write subsequent arguments to their exact outgoing stack slots; apply required sign/zero extension.
9. **Emit call and return:** issue the call only after every argument has been placed; capture RAX according to the declared return type and preserve existing expression semantics.
10. **Restore frame:** restore RSP exactly on all normal control-flow paths; preserve required nonvolatile registers and unwindability.

No imported-call helper may accept opaque preloaded register state as a substitute for typed arguments. The same ABI plan must be inspectable/testable independently from machine-code emission.

## 5. Required test matrix

### 5.1 Arity and placement

Test 0, 1, 2, 3, 4, 5, 6, 8, 12 and 16 arguments where supported. Verify each argument with unique, non-symmetric sentinel values so permutations and duplicate values cannot pass accidentally. Include nested calls and calls whose argument expressions themselves invoke functions.

### 5.2 Width and signedness

Cover each supported integer width and both signed and unsigned values at boundaries: zero, one, maximum positive, sign bit, all-ones, and values requiring zero-extension. Verify negative signed values retain sign semantics and unsigned values do not undergo accidental sign extension. Include return values of every supported width.

### 5.3 Evaluation and register pressure

- Each argument expression executes exactly once.
- Side-effecting arguments preserve the language's specified evaluation order.
- Early argument values survive later expressions that use volatile registers.
- Nested call lowering does not corrupt staged arguments.
- No hidden dependency on a particular scratch-register value.

### 5.4 Frame and ABI invariants

- Exactly 32-byte minimum shadow space.
- Correct outgoing stack slots for argument five onward.
- Correct caller/callee offset mapping.
- RSP is 16-byte aligned at each CALL.
- Stack reservation and restoration are exact for zero through maximum supported arity.
- No integer overflow in frame-size arithmetic.
- Nonvolatile RBX, RBP, RSI, RDI, R12-R15 remain preserved.
- Generated prologues/epilogues remain compatible with the existing unwind metadata emitter.
- Large frame stack probing remains intact.

### 5.5 Negative tests

Reject wrong arity, incompatible types, implicit lossy conversions, unsupported FP/vector/aggregate/variadic/callback forms, unresolved imports, duplicate signatures, malformed declarations and frame-size overflow. Each rejection must be deterministic, source-located, and occur before emitting a runnable PE.

### 5.6 Independent evidence

Tests must inspect both semantic ABI plans and final emitted machine code/PE behavior. Byte-pattern-only checks are insufficient. Native Windows runtime execution must prove argument values, return values, register preservation, stack alignment and stack argument placement. The verifier must independently validate structural invariants without trusting compiler-internal plan objects.

## 6. Required deliverables

- A documented canonical function-signature representation shared by parser, type checker and code generator.
- A deterministic ABI classification/placement planner.
- Unified call lowering for internal Sharnou calls and imported native calls.
- Source-located fail-closed diagnostics for unsupported signatures.
- A focused test fixture and PowerShell Windows test runner.
- Workflow integration that runs the new tests on the exact PR head and retains H.1/H.2/H.3, H.4.0-B and inherited DGA-GFX regressions.
- A concise design note documenting evaluation order, register allocation, stack offsets, signedness and unsupported classes.

## 7. Scope and security boundaries

H.4.0-C is an ABI compiler milestone only. It must not add or enable DNS resolution, Winsock startup/socket operations, network transport, TLS/Schannel, HTTP, crawling, external search, model inference, process execution, process-broker authority, credential access, or new network permissions. It must not activate model readiness. No third-party tokenizer or inference runtime is introduced.

Do not merge PR #60 as a side effect of beginning H.4.0-C. Preserve the exact parent head and keep this milestone on an isolated branch. No release or executable publication is authorized.

## 8. Acceptance criteria

H.4.0-C is complete only when:

1. Every supported direct call uses the same signature-driven lowering path.
2. No call site manually preloads RCX/RDX/R8/R9.
3. The required positive and negative matrix passes on a Windows runner.
4. Native runtime probes prove values, order, widths, signedness, return behavior, stack layout, alignment and nonvolatile preservation.
5. PE structural verification passes independently.
6. Stack probing and unwind metadata regressions remain green.
7. H.1/H.2/H.3, H.4.0-B and inherited DGA-GFX regression gates remain green on the exact tested commit.
8. Unsupported ABI classes fail closed with source diagnostics.
9. Model readiness and process/network authority remain unchanged and blocked.

Passing H.4.0-C does not close H.4.0-D (OS unwind-walk qualification) or H.4.0-E (frozen baseline provenance). H.4.0-F remains final reconciliation and acceptance.

## 9. Exit status vocabulary

Use only evidence-backed states: DESIGN, IMPLEMENTATION_STARTED, IMPLEMENTED, WINDOWS_TEST_PENDING, WINDOWS_TEST_FAILED, WINDOWS_TEST_PASSED, REVIEWED, ACCEPTED. A green workflow alone does not mean ABI_ACCEPTED.

**Current milestone state: IMPLEMENTATION STARTED. Generated signed-i32 direct calls use the canonical Win64 plan. Native imported/intrinsic call migration and exact-head Windows qualification remain pending. ABI NOT ACCEPTED.**
