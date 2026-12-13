# SharnouDevAgent SQS 1.1 Disposition Engine - bounded implementation

**Component:** Deterministic qualification disposition core  
**Policy:** SQS 1.1  
**Implementation status:** IMPLEMENTED - bounded core; Windows exact-head CI PASS (72/72); SQS technical disposition DEFER pending independent review.  
**Execution authority:** DISABLED.

## Purpose and scope

This component reduces a versioned qualification record to one technical outcome: ACCEPT, REVISE, DEFER or EXCLUDE. It is a deterministic policy kernel consumed by DevAgent automation. It is not a language model, test runner, evidence collector, independent reviewer, permission broker, merge bot or release controller.

The engine consumes pre-verified evidence facts and binds them to the exact target commit/tree, policy scope and requirement set. It does not make an artifact trustworthy merely because an input JSON record contains a boolean saying "verified"; the evidence producer and independent verifier must be separately qualified and their raw artifacts must be independently inspected. The kernel verifies the structure and identity bindings it is given, then applies SQS 1.1 precedence.

## Components

- Tools/DevAgent/QualificationDisposition.psm1: deterministic aggregation, strict record shape validation, evidence identity binding, duplicate-criterion rejection, meta-verifier gates, risk-tier rules and canonical input digest.
- Tools/DevAgent/Resolve-QualificationDisposition.ps1: strict UTF-8/no-BOM JSON CLI, duplicate-property rejection, disposition report output and stable exit codes.
- Tests/Test-QualificationDisposition.ps1: outcome, precedence, missing/stale evidence, verifier failure, oracle, risk-tier, duplicate-key, CLI and input-mutation sensitivity fixtures. These are decision-kernel regression controls, not a completed independent mutation-testing programme.
- .github/workflows/devagent-qualification-disposition.yml: pinned Windows PowerShell Core 7.7.1 exact-head qualification.

## Deterministic decisions

- REVISE: proven mandatory defect, verified critical discrepancy, an in-scope verifier failing its own meta-tests, verified evidence-package corruption, or independent review reporting a proven defect.
- DEFER: missing/stale/unverified evidence, unknown criterion, incomplete requirement mapping, unaccepted predecessor, unqualified external verifier, insufficient independent methods, or missing/stale independent review.
- EXCLUDE: only when the entire frozen unit is proven out of scope or an exact duplicate/superseded unit, every criterion is explicitly NOT_APPLICABLE with rationale, and a canonical reference is recorded where duplication is claimed.
- ACCEPT: at least one mandatory in-scope requirement exists; every mandatory requirement is PASS with current exact-head evidence and an independently qualified oracle; meta-verification, evidence package, independent review and predecessors are all accepted; no unexplained critical discrepancy remains.

REVISE outranks DEFER; DEFER outranks whole-unit EXCLUDE; EXCLUDE is only reachable when the unit has no mandatory in-scope criteria and every criterion is justified NOT_APPLICABLE; ACCEPT is the final state only after every gate passes. Empty requirement sets DEFER.


## Exact-head implementation qualification

- Current qualification candidate HEAD: `9e67a7b78cf01051bd38c0258c5a51aa8190a36f`.
- Exact-head Windows PR workflow: [run #49109161059](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/49109161059).
- Runtime: PowerShell Core 7.7.1; official portable archive SHA-256 `8F4C3878C8DA9A5A599C23294FD585AB3C4269A4EC140CF18B7904CDCA132A48`.
- PowerShell parser: module, CLI and test script all PASS.
- Disposition regression suite: 72 passed, 0 failed.
- Exercised outcomes: ACCEPT, REVISE, DEFER and EXCLUDE, including mixed FAIL+UNKNOWN precedence, empty scope fail-closed handling, N/A plus mandatory PASS, whole-unit exclusion proof, duplicate canonical issue, exact-head evidence binding, stale/missing/unverified evidence, unqualified or failed verifiers, R3 dual-method requirement, package discrepancy, reviewer findings, duplicate requirement IDs/JSON keys and CLI exit semantics.
- Evidence artifact: #16674231987, `sqs-disposition-engine-windows-evidence`, ZIP SHA-256 `cc05894ed02f1ace16119701fc075ec3fc2963e62c732f95950afb950c1e598f`. Downloaded archive was inspected; it contains one 239-byte JSON summary reporting 72/72 PASS, zero failures.
- Additional fail-closed regression cases prove that whole-unit EXCLUDE is blocked by a failed verifier (REVISE), unknown verifier status (DEFER), evidence archive corruption (REVISE) and missing independent review (DEFER).
- The bounded code had no changes after its 72/72 run; the latest exact-head run also re-parsed the sources and reran the complete 72-case suite at `9e67a7b78cf01051bd38c0258c5a51aa8190a36f`. Its aggregate SQS technical disposition is DEFER pending independent review, not ACCEPT. The evidence inputs' external truth, actual artifact download/verification service, independent reviewer service, cross-project dependency crawler, automated patch loop, durable task/restart journal, local inference and native SharnouDevAgent executable are not qualified by this run.

## Explicit non-claims

This bounded implementation does not:
- run test suites or inspect downloaded archives itself;
- authenticate the truth of external evidence references on its own;
- implement DevAgent model inference, task planning, GitHub automation or a permanent independent-review service;
- persist durable task/checkpoint state;
- patch source or invoke processes;
- authorize writes, code execution, PR approval/merge, release or deployment;
- qualify a native SharnouDevAgent.exe or the final standalone Engine product.

The current implementation uses the repository's PowerShell/.NET bootstrap scripting layer as a bounded orchestration component. That is not a claim that the final SharnouDevAgent product runtime is native/self-hosted or that PowerShell becomes a shipped product dependency. Full agent integration remains governed by issue #14 and its existing prerequisites.
