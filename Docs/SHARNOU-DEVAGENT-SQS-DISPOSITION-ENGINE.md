# SharnouDevAgent SQS 1.1 Disposition Engine - bounded implementation

**Component:** Deterministic qualification disposition core  
**Policy:** SQS 1.1  
**Implementation status:** Candidate implementation; Windows exact-head qualification pending.  
**Execution authority:** DISABLED.

## Purpose and scope

This component reduces a versioned qualification record to one technical outcome: ACCEPT, REVISE, DEFER or EXCLUDE. It is a deterministic policy kernel consumed by DevAgent automation. It is not a language model, test runner, evidence collector, independent reviewer, permission broker, merge bot or release controller.

The engine consumes pre-verified evidence facts and binds them to the exact target commit/tree, policy scope and requirement set. It does not make an artifact trustworthy merely because an input JSON record contains a boolean saying "verified"; the evidence producer and independent verifier must be separately qualified and their raw artifacts must be independently inspected. The kernel verifies the structure and identity bindings it is given, then applies SQS 1.1 precedence.

## Components

- Tools/DevAgent/QualificationDisposition.psm1: deterministic aggregation, strict record shape validation, evidence identity binding, duplicate-criterion rejection, meta-verifier gates, risk-tier rules and canonical input digest.
- Tools/DevAgent/Resolve-QualificationDisposition.ps1: strict UTF-8/no-BOM JSON CLI, duplicate-property rejection, disposition report output and stable exit codes.
- Tests/Test-QualificationDisposition.ps1: outcome, precedence, missing/stale evidence, verifier failure, oracle, risk-tier, duplicate-key, CLI and mutation-sensitivity fixtures.
- .github/workflows/devagent-qualification-disposition.yml: pinned Windows PowerShell Core 7.7.1 exact-head qualification.

## Deterministic decisions

- REVISE: proven mandatory defect, verified critical discrepancy, an in-scope verifier failing its own meta-tests, verified evidence-package corruption, or independent review reporting a proven defect.
- DEFER: missing/stale/unverified evidence, unknown criterion, incomplete requirement mapping, unaccepted predecessor, unqualified external verifier, insufficient independent methods, or missing/stale independent review.
- EXCLUDE: only when the entire frozen unit is proven out of scope or an exact duplicate/superseded unit, every criterion is explicitly NOT_APPLICABLE with rationale, and a canonical reference is recorded where duplication is claimed.
- ACCEPT: at least one mandatory in-scope requirement exists; every mandatory requirement is PASS with current exact-head evidence and an independently qualified oracle; meta-verification, evidence package, independent review and predecessors are all accepted; no unexplained critical discrepancy remains.

REVISE outranks DEFER; DEFER outranks whole-unit EXCLUDE; EXCLUDE is only reachable when the unit has no mandatory in-scope criteria and every criterion is justified NOT_APPLICABLE; ACCEPT is the final state only after every gate passes. Empty requirement sets DEFER.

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
