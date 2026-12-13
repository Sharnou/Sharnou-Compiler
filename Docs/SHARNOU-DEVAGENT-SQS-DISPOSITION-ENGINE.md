# SharnouDevAgent SQS 1.1 Disposition Engine - bounded implementation

**Component:** Deterministic qualification disposition core  
**Policy:** SQS 1.1  
**Implementation status:** IMPLEMENTED - bounded core; exact-head Windows CI PASS (104/104) at source head `f97383646aae326aef43839edb391030a1505150`; SQS technical disposition DEFER pending separately qualified independent review and predecessor acceptance.  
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


## 2026-12-13 — independent-review findings and bounded repair candidate

The independent exact-head review of 41f0e774c64945c2be15646a5ed31dff943528f0 confirmed the then-current 72/72 Windows result and identified five repair areas. This revision addresses those findings on the existing PR #240 branch; it does not create a new milestone or PR.

- EXCLUDE predecessor ordering: a whole-unit exclusion can return only when the predecessor disposition is ALL_ACCEPTED. NOT_ACCEPTED and UNKNOWN now fall through to DEFER.
- Frozen requirement manifest: each record must carry scope.requirementManifest, a closed array of unique requirement IDs with mandatory/applicability/severity metadata and any N/A rationale. The kernel recomputes its canonical SHA-256 using ordinal ID ordering, compares it with scope.scopeSha256, requires independently verified exact-target scope.manifestEvidence, and reconciles every criterion against the manifest. Missing, extra, or metadata-divergent criteria cannot ACCEPT; omitted mandatory entries are reported UNKNOWN.
- Evidence boundary: the manifest digest detects mismatch and binds the supplied manifest to evidence metadata; it does not authenticate an external artifact or turn a self-asserted boolean/hash into proof. The producer and independent verifier for the frozen scope manifest remain separately qualified dependencies.
- Workflow anti-shrink gate: the Windows workflow validates the summary schema, SQS version, suite/runtime IDs, zero failures, equal passed/total counts and a frozen minimum of 104 assertions.
- Parser adversarial fixtures: nested duplicate keys, BOM, malformed/truncated/overlong UTF-8, surrogate UTF-8, NUL, oversized input, over-depth JSON, comments, trailing commas, non-object roots and valid non-ASCII UTF-8.
- CLI matrix: direct exit-code assertions for ACCEPT=0, REVISE=10, DEFER=11, EXCLUDE=12 and malformed input=2; stale output is removed so malformed input cannot leave a misleading prior report.

This is a repair candidate only. Its new exact-head Windows workflow, artifact download/inspection, and subsequent independent source review must complete before the technical disposition can change. Execution authorization remains DISABLED; the complete SharnouDevAgent remains NOT QUALIFIED.


## 2026-12-13 — current repair qualification (supersedes earlier candidate status)

The latest source head is `40bdbd5ed55e1d9e252ea86d0a6be61be11aea56` on the existing PR #240 branch. The earlier 72/72 evidence remains historical evidence for its exact tested head; it is not used as the current qualification result.

- Exact-head Windows push workflow [#49118535146](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/49118535146): SUCCESS on `40bdbd5ed55e1d9e252ea86d0a6be61be11aea56`.
- PowerShell Core 7.7.1 installation/version verification and exact checkout SHA verification: PASS.
- Parser validation: module, CLI and test runner all PASS.
- Regression/CLI suite: **102 passed, 0 failed**. The expanded cases cover the two EXCLUDE predecessor negatives; frozen scope-manifest omission/mismatch/stale-head cases; nested duplicate keys, malformed UTF-8 variants, BOM, NUL, byte/depth bounds, comments, trailing commas, root type and valid non-ASCII UTF-8; and all five CLI exit codes including stale-report cleanup.
- Workflow summary schema/policy/suite/runtime identity checks and the frozen 102-assertion minimum: PASS.
- Artifact #16677644085 was downloaded and independently inspected. ZIP SHA-256: `66c10bea49f6ab42dca034e38b0bf73a01721750c2a2920da0af9d93a2a1da84`. It contains exactly one 241-byte `SQS-Disposition-TestSummary.json`; extracted summary reports SQS-1.1 / `SQS-DISPOSITION-CORE-1` / PowerShell Core 7.7.1 / 102 passed / 0 failed / result PASS.
- The first repair run #49118302006 failed in test-fixture setup before producing a summary; the fixture was corrected on the same branch and the later exact-head run above passed. The failed run remains in Actions history.
- **Finding repair status:** the five findings from review of `41f0e774c64945c2be15646a5ed31dff943528f0` have corresponding implementation and regression changes. A second-pass source/artifact review is recorded separately; it is not a substitute for a separately qualified reviewer service or an independent local Windows runtime replay.
- **Current SQS technical disposition: DEFER, not ACCEPT.** The component kernel still consumes externally supplied manifest/evidence trust facts; this PR does not implement or qualify the external evidence acquisition/authentication or independent-review services. PR #239, the SQS rulebook predecessor, remains a separate prerequisite and is not promoted by this PR.
- PR #240 remains OPEN / DRAFT / UNMERGED. Execution authorization remains DISABLED. The complete SharnouDevAgent remains NOT QUALIFIED and model-facing execution remains DISABLED. No merge, release, deployment or product promotion is authorized by these test results.


## Additional CLI safety correction before the next exact-head run

A second-pass edge-case inspection found that the CLI's failure cleanup could delete the input file when `InputPath` and `OutputPath` referred to the same path: alias rejection happened before output deletion, but the catch path did not preserve that distinction. The CLI now tracks whether the output path has passed the alias/parent/path checks before attempting cleanup. A same-path invocation is rejected without deleting or modifying the input record. Cleanup failures are reported explicitly rather than silently suppressed.

Two new regression assertions verify exit code 2 for aliased input/output paths and byte-for-byte preservation of the input record. The workflow floor is raised to 104 assertions for the next exact-head qualification. This correction is not yet qualified until the exact-head Windows workflow and evidence artifact are inspected.


## 2026-12-13 — latest CLI safety repair and exact-head qualification

This entry supersedes the preceding 102/102 repair qualification for current source status. The five original review findings remain repaired; a further edge-case audit also closed an input/output alias hazard in the CLI.

- Source head: `f97383646aae326aef43839edb391030a1505150`.
- Exact-head Windows push workflow [#49118964489](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/49118964489): SUCCESS on that exact SHA.
- PowerShell Core 7.7.1 verification, exact checkout SHA verification, and parser validation of the module, CLI and test runner: PASS.
- Expanded regression/CLI suite: **104 passed, 0 failed**. The two new alias assertions verify that identical `InputPath` and `OutputPath` are rejected with exit code 2 and that the input record remains byte-for-byte unchanged. This closes the catch-path cleanup risk that could otherwise remove the input when a caller supplied the same path twice.
- Workflow summary schema/policy/suite/runtime checks and frozen 104-assertion minimum: PASS.
- Artifact #16678242291 was downloaded and independently inspected. ZIP SHA-256: `432d08d2ee9e2d59467b6a91927c476688bba902f756026edd844106495c699b`. The ZIP contains exactly one 241-byte `SQS-Disposition-TestSummary.json`; extracted summary reports `SQS-1.1`, `SQS-DISPOSITION-CORE-1`, `POWERSHELL_CORE_7_7_1`, 104 passed, 0 failed, 104 total, `result=PASS`, and an empty failure list.
- The CLI now marks an output path eligible for cleanup only after checking that it is not the input path and that it resolves to an allowed file target. Cleanup failures are surfaced explicitly; they are not silently suppressed. A same-path rejection does not enter output cleanup.
- The prior 72/72 run remains historical; the earlier repair run #49118302006 failed before test execution due to an invalid duplicate-manifest fixture, and the corrected later runs are separately retained. No failed run is reclassified.
- **Review boundary:** exact-head source review and artifact/log verification are documented in the PR review. This repository's current connected account owns the PR, so its COMMENT review is not a third-party reviewer identity or a substitute for the separately qualified independent-review service. No separate local PowerShell replay is claimed.
- **Current SQS technical disposition remains DEFER, not ACCEPT.** The kernel still consumes externally supplied manifest/evidence trust facts; artifact acquisition/authentication and the independently qualified review service are separate unqualified dependencies. The SQS predecessor PR #239 remains OPEN / DRAFT / UNMERGED and is not accepted by this implementation.
- PR #240 remains OPEN / DRAFT / UNMERGED. Model-facing execution remains DISABLED; the complete SharnouDevAgent remains NOT QUALIFIED. No merge, release, deployment or product promotion is authorized.

The subsequent documentation-only commit is also subjected to the same exact-head Windows workflow. The code/test/workflow sources described above are unchanged by that documentation update.
