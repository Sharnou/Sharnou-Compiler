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

## 5. Acceptance status

**Source implementation and test/workflow integration are staged; exact-head Windows qualification is PENDING.**

Acceptance requires:
1. All CA-2.2 depth-boundary cases satisfy their expected result.
2. No timeout, `CallDepthOverflow`, abnormal exit or PE emitted after an over-limit diagnostic.
3. Every accepted PE independently passes the verifier.
4. The 768-module acyclic control remains compiled and the import cycle is rejected.
5. The exact same workflow head passes H.4 ABI/unwind gates and the unchanged E.3.2 frozen 83/83 final evidence gate.
6. The historical original 79/83 failure remains preserved.
7. Candidate source, test, workflow, artifacts and results have exact commit/hash provenance.

PR #85 remains the pre-fix audit evidence. CA-2.2 is a separate repair candidate. No default-branch update, baseline promotion, merge or release is authorized by this engineering work.

## 6. Remaining compiler audit work

CA-2.2 addresses the observed recursion failure families only. It does not complete the compiler-wide audit. CA-4 PE emission/relocations/unwind edge cases and CA-6 cross-component/provenance checks remain open; additional front-end resource limits, lexer/token-count ceilings, module graph policy and error-recovery behavior require separate adversarial review. Do not claim all compiler defects are eliminated.
