# CA-2.1 - Frontend recursion and depth audit

**Date:** 2026-11-30  
**Campaign:** CA-2026-11-30 compiler integrity audit  
**Tracking issue:** [#83 - Reproduce and bound frontend/parser recursion depth](https://github.com/Sharnou/Sharnou-Compiler/issues/83)  
**Candidate branch:** `devagent-ca2-frontend-depth-audit-20261130`  
**Parent code head:** `c395ce4174cacf557fcad2a53d0d9464af6aebe2` on the CA-1.2 isolated candidate stack.

## 1. Frozen reference rule

The E.3.2 isolated Fix1 candidate passed the original five M1-M6 suites exactly 83/83 in Windows run [46333190686](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46333190686). That result remains a frozen reference. This audit adds independent tests; it must not modify the five historical suite drivers, original archive, embedded sidecar, archived compiler/verifier, or E.3.2 artifact.

The historical original M1-M6 replay remains separately recorded at 79 executed, 36 passed, 43 failed, 0 skipped. It must never be overwritten by candidate evidence.

## 2. Initial static observations - not yet a confirmed defect

Review of `Stage0/SharnouCompiler.ps1` identified potentially unbounded recursive paths:

- `Parse-Unary` recursively consumes repeated unary operators.
- `Parse-Primary` / `Parse-Expression` recursively parse nested parentheses and nested call arguments.
- `Parse-BlockStatement` / `Parse-Statement` recursively parse nested blocks and control-flow bodies.
- `Load-Module` recursively traverses module-import dependencies.
- Semantic/AST walks including `Get-ConstantValue`, `Get-ExpressionNodeCount`, and `Get-StatementsNodeCount` recurse over AST depth.

A static recursive call graph does not by itself prove a runtime defect. The first objective is bounded Windows reproduction before any compiler source is changed.

## 3. Pre-fix adversarial observation

`Tests/Frontend/Test-FrontendDepthIntegrity.ps1` launches one Windows PowerShell child process per test input. A child that stack-overflows or hangs cannot directly terminate the parent workflow host. The harness retains source/output identity, child exit code, timeout status, stdout/stderr hashes, process duration, and whether a source-located diagnostic was produced.

Initial corpus (depth 768):
1. shallow valid compile control;
2. repeated unary operators;
3. nested parentheses;
4. nested statement/control-flow blocks;
5. left-deep constant-expression/AST traversal.

Initial observation mode is explicitly non-mutating: `-RecordExistingGaps`. It records behavior without modifying compiler source or treating a merely suspicious source pattern as a confirmed finding. A controlled line/column diagnostic is distinct from a crash, timeout or unbounded outcome.

## 4. Repair acceptance if a defect is reproduced

Any repair must be a separate, hash-pinned compiler candidate. Limits must be enforced before recursive descent, with deterministic file/line/column diagnostics, and must cover the relevant parser/semantic path rather than only the first caller. Parser/module state must remain consistent after errors.

Boundary tests must include values below, at and above each documented limit. Module cycle rejection and maximum acyclic import depth are separate cases. Source-size, token-count, module-count and total-token budgets must be reviewed independently; a recursion guard is not a substitute for resource limits.

Every post-fix negative input must exit normally with a bounded source diagnostic, leave no partial executable, and avoid timeout/abnormal process termination. Shallow and representative existing language features must continue to compile and execute.

## 5. Qualification sequence

1. Reproduce and archive pre-fix behavior on Windows PowerShell 5.1.
2. Review the evidence and establish which depth path is actually defective.
3. Add a separate fix only for confirmed paths.
4. Add boundary-focused parser, semantic, module-graph and negative tests.
5. Run exact-head Windows qualification.
6. Rerun the unchanged E.3.2 83-case candidate reference and inspect its artifact/hashes.
7. Preserve the original historical failure and all immutable provenance.

CA-2.1 does not close the entire CA-2 frontend audit. Other lexer progress/encoding, literal range, diagnostics, module path canonicalization, namespace, signature and semantic consistency questions remain open. CA-3 through CA-6 remain separate.

## 6. Current status

- CA-1 verifier and Stage0 FirstThunk work: Windows-qualified on isolated PR #79/#80 stack.
- CA-2.1 source-level recursion/resource hypothesis: IDENTIFIED BY STATIC REVIEW; NOT YET CONFIRMED.
- Pre-fix Windows reproduction: PENDING exact-head workflow.
- Compiler source repair: NOT STARTED pending actual evidence.
- Frozen E.3.2 83/83 reference: PRESERVED.
- Baseline/default branch/release promotion: NOT AUTHORIZED.
