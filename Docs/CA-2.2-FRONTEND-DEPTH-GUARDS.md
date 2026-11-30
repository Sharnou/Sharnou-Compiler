# CA-2.2 - Bounded Frontend, Semantic AST and Code-Generation Depth

**Date:** 2026-11-30  
**Repository:** `Sharnou/Sharnou-Compiler`  
**Candidate branch:** `devagent-ca2-frontend-depth-fix-20261130`  
**Audit parent:** PR #85 / `devagent-ca2-frontend-depth-audit-20261130`  
**Scope:** Repair only the four reproduced recursive parser/semantic failure families, with independent Windows boundary qualification.

## 1. Confirmed pre-fix evidence

CA-2.1 exact-head Windows run [46390517541](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46390517541) reproduced four independent PowerShell `CallDepthOverflow` failures at nesting depth 768:

- repeated unary operators;
- nested parenthesized expressions;
- nested `if` statement blocks;
- a valid left-deep constant arithmetic expression.

Each case ran in a separate Windows PowerShell 5.1 child process, did not time out, produced no PE, and returned process exit code 0 despite the compiler error. This is an uncontrolled PowerShell call-depth failure, not evidence of a native CLR `StackOverflowException`.

The shallow valid control compiled. A 768-module acyclic import chain also compiled; **module-loader depth is not claimed as a reproduced defect**. CA-2.1 audit evidence is retained separately in PR #85 and artifact [15362886393](https://github.com/Sharnou/Sharnou-SharnouCompiler/actions/runs/46390517541/artifacts/15362886393).

## 2. Repair contract

The candidate introduces fixed, deterministic recursion budgets. The guards execute before the next recursive descent and produce source-located Sharnou diagnostics:

| Resource | Maximum accepted depth | Rejected case |
|---|---:|---:|
| Nested parenthesized/call-argument expressions | 24 | 25 |
| Consecutive unary operators | 64 | 65 |
| Nested statement blocks | 64 | 65 |
| Semantic/code-generation AST traversal | 64 | 65 |

The same AST-depth policy is applied to constant evaluation, frame-size AST counting, expression emission, statement emission and builtin-presence traversal. This is defense in depth: parser guards reject excessive source nesting before stack growth, while downstream passes independently reject malformed or unexpectedly deep AST inputs.

The parser's block scope and depth counter are now restored in a `finally` block on both successful and exceptional exits. Function parser scope/context state is likewise restored in `finally`, preventing a failed function parse from leaking a partially active parser context.

### Module-loader disposition

The 768-module acyclic import chain passed the original audit. CA-2.2 keeps this chain as a **successful control**, rather than imposing an unsubstantiated new module-depth limit. The existing explicit import-cycle detection is exercised separately with a two-module cycle; it must reject the graph with the expected cycle diagnostic and no output PE.

## 3. Windows adversarial boundary tests

`Tests/Frontend/Test-FrontendDepthGuards.ps1` runs every compiler case in an isolated Windows PowerShell 5.1 process and records its source hash, exit code, timeout state, stdout/stderr hashes, output hash, and verifier result.

The suite covers:
- shallow valid compilation;
- unary depth 64 accepted and 65 rejected;
- parentheses depth 24 accepted and 25 rejected;
- nested call-argument depth 24 accepted and 25 rejected;
- nested block depth 64 accepted and 65 rejected;
- left-deep semantic AST depth 64 accepted and 65 rejected;
- the 768-module acyclic chain remains compilable;
- a two-module import cycle is rejected without an executable.

Every accepted case must produce an executable that independently passes `Tools/SharnouPEVerify.ps1`. Every over-limit case must return a controlled file/line/column diagnostic and produce no PE. The cycle control must produce the explicit cycle-rejection diagnostic and no PE. No test accepts `CallDepthOverflow`, timeout, abnormal process exit or an unverified executable.

## 4. Frozen regression reference

The H.4.0-E.3.2 isolated Fix1 reference remains untouched:

- Exact-head Windows workflow #46333190686, tested compiler head `244b7ae83b059b5f40399989b965c69a68cb42af`.
- Artifact #15338912261; 83 executed, 83 passed, 0 failed, 0 skipped.
- Frozen candidate `Hello.exe` SHA-256: `8371aad207135aa2213e963b9223dec006ca2db8578bdb215e68bd59dbe4d23e`.
- The original, unmodified M1-M6 historical failure remains separately preserved at 79 executed / 36 passed / 43 failed / 0 skipped.

CA-2.2 adds tests; it does not rewrite or replace this frozen reference, the original archive/sidecar, or the five original M1-M6 suite drivers. The full Windows workflow must rerun the unchanged E.3.2 replay and its final evidence gate.

## 5. Exact-head Windows qualification - PASS

Workflow [46405082448](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46405082448) completed SUCCESS on exact code/workflow head `db60699bceb25f1b2eeaaba77715177fbe95dd8f`.

Boundary artifact [15370849472](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46405082448/artifacts/15370849472), 173,917 bytes, SHA-256 `d875973af1e7ce29edc37000ea6ee3537ea29bf0db188eb7384741fd1c449073`, reports 13 cases and 13 assertions passed, zero failed. The compiler source SHA-256 is `029976fe8be1022855de2f2fed0cdb9fd1bbae84584fa4e8825017aa0512a906`; the test source SHA-256 is `58cdfea50a0050ca85416c4a899398ed0d74d4fd5cf8c36b417ab9d486650ba1`.

The accepted boundary values compiled and their PEs passed the independent verifier. The over-limit cases returned controlled source-located diagnostics and emitted no PE. The 768-module acyclic chain compiled; the two-module cycle was rejected. No timeout, CallDepthOverflow or abnormal child exit occurred.

The same full workflow reran the unchanged E.3.2 frozen reference. Artifact [15371399658](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46405082448/artifacts/15371399658), 120,747 bytes, SHA-256 `6c6ba482c81448864cdb735c434193de1045c9792623c2d317bcc902b0aafff6`, records exactly 83 executed, 83 passed, zero failed, zero skipped. The original unmodified M1-M6 replay remains preserved at 79 executed, 36 passed, 43 failed, zero skipped.

PR #85 remains the pre-fix audit evidence. CA-2.2 is a separate repair candidate in PR #89, OPEN / DRAFT / UNMERGED. It has not changed the E.3.2 artifact, frozen five suite drivers, original archive, sidecar or default branch. No baseline promotion or release is authorized.

## 6. Remaining compiler audit work

CA-2.2 addresses the observed recursion failure families only. It does not complete the compiler-wide audit. CA-4 PE emission/relocations/unwind edge cases and CA-6 cross-component/provenance checks remain open; additional front-end resource limits, lexer/token-count ceilings, module graph policy and error-recovery behavior require separate adversarial review. Do not claim all compiler defects are eliminated.
