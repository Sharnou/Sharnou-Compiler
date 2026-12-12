# SharnouDevAgent Portfolio Architecture, Resume State and Independent Reviewer Plan

**Plan date:** 2026-12-12  
**Repository:** `Sharnou/Sharnou-Compiler`  
**Authoring baseline:** `a460d4b5131bd8a7d1cfcb3ff34ae6cd18224fb3` on branch `Sharnou-Compiler`  
**Related scope:** Sharnou Compiler, Sharnou IDE, Sharnou Engine, and the separately qualified SharnouDevAgent reviewer  
**Status:** AUTHORIZED FOR DEVELOPMENT PLANNING; IMPLEMENTATION AND PRODUCT QUALIFICATION NOT YET ESTABLISHED

## 1. Authorization and truth boundary

The owner explicitly revoked the prior stop instruction for SharnouDevAgent development on 2026-12-12. That reversal authorizes work to resume under the existing project and security constraints. It does not retroactively qualify old branches, approve old PRs, enable model-directed process execution, or establish that a native DevAgent is running.

This plan distinguishes four separate facts:

- **Authorized:** the user has restored permission to resume SharnouDevAgent development.
- **Repository-present:** source, designs, tests, issues or PRs exist in GitHub.
- **Qualified:** exact-head output has been executed, inspected and accepted against objective criteria.
- **Deployed/active:** a final native executable has been installed/launched and its persistent runtime/restart behavior has been proven on the intended Windows host.

At this plan's creation, SharnouDevAgent is **AUTHORIZED / NOT YET A QUALIFIED PRODUCT / NOT DEPLOYED**. The native test orchestrator on PR #7 is not the autonomous agent. The process broker on PR #18 is not currently security accepted. A local model runtime, durable agent worker, exact restart-recovery evidence, and final SharnouDevAgent executable have not been established.

The user requires outcome-driven progression. A plan, issue, architecture diagram, green policy check, model confidence, or owner statement is not a substitute for actual artifacts and reproducible evidence. Use only these engineering dispositions where applicable: `ACCEPT`, `REVISE`, `DEFER`, `EXCLUDE`. Unknown, missing, stale or inconclusive evidence remains unaccepted.

## 2. Product architecture and repository ownership

SharnouDevAgent is the first-party development subsystem hosted by Sharnou Engine. Its implementation and language/runtime contracts may be coordinated from the Compiler repository, but the shipped user-facing host is SharnouEngine.exe. The subsystem coordinates Compiler, IDE, Engine and Honour War projects without making IDE mandatory.

```text
                         User / Project Owner
                                  |
                       Sharnou IDE control surface
                project selection / approvals / status UI
                                  |
                       Versioned local IPC contract
                                  |
                      SharnouEngine.exe / Engine-hosted SharnouDevAgent
          +-----------------------+------------------------+
          |                       |                        |
     Agent Kernel           Durable State             Policy Engine
     task DAG               event journal             capability rules
     scheduler              checkpoints               approval gates
     resume coordinator     evidence index            budgets/limits
          |                       |                        |
          +-----------------------+------------------------+
                                  |
                        Typed Tool Registry
               +------------------+------------------+
               |                  |                  |
          Repo adapters       Compiler adapter    Engine adapter
          IDE adapter         build/verify        asset/runtime inspect
          GitHub read/write   tests/artifacts     read-only by default
          web research        PE inspection       no game-runtime mutation
               |
        Staging transaction service
        bounded diff / validate / rollback
               |
     +---------+----------------------------------------------+
     |                                                        |
 Developer worker                                   Independent reviewer
 separate implementation                            separate implementation
 write-limited staging tree                         immutable read-only inputs
 developer cognition identity                       reviewer cognition identity
 no self-approval                                   no write/merge authority
     |                                                        |
     +-------------------- Evidence Package ------------------+
                                  |
                      Independent report verifier
                     hashes / schema / provenance / policy
```

### 2.1 SharnouDevAgent core

The core owns task intake, planning, dependency scheduling, repository state reconciliation, durable journaling, checkpointing, evidence indexing, tool permission decisions, bounded repair transactions, and resume reporting. It is an Engine-hosted Sharnou-owned subsystem shipped within the official SharnouEngine product package; it is not a separately installed or independently required user-launched application. The final native implementation must be built through Sharnou's owned compiler route after that route is qualified. The only required product entry point remains SharnouEngine.exe, as defined by Engine issue #94.

The agent is project-scoped. Each configured project has an explicit repository/workspace identity, allowed roots, branch policy, permitted network hosts, credential scope, build/test catalog and evidence policy. The agent must never silently broaden these boundaries.

### 2.2 Sharnou IDE

The Engine is the primary user-facing surface for the workspace, DevAgent, research and REA capabilities. Sharnou-IDE is an optional authoring/migration/review client. It may display tasks, diffs, run logs, evidence, blockers and resume summaries through a versioned IPC contract, but it must not be a required parent/controller, become the source of truth for task state, or bypass the Engine-hosted DevAgent policy engine.

Existing IDE milestones remain controlling: umbrella audit #4, source/capability inventory #5, and contract/dependency audit #6. The current IDE source audit records project-schema version mismatch, asset-policy disagreement, side effects in validation, missing executable adapters/scheduler and unbound runtime path selection. These are unresolved findings, not silently repaired by this plan.

### 2.3 Sharnou Compiler

The Compiler owns the Sharnou language, frontend, IR, AMD64 backend, PE writer/verifier, runtime and compiler-specific test tools. DevAgent consumes explicit versioned compiler interfaces and invokes only registered, verified operations after the broker is qualified.

Do not represent the existing PowerShell/.NET Stage0 bootstrap as a self-hosted native compiler. Do not pass C++ Engine code into Stage0 or relabel the bootstrap as a C++ compiler. Do not adopt MSVC, Visual Studio, MSBuild, LLVM/Clang, MinGW, CMake, external assemblers/linkers, Unity, Unreal or an external compiler as a substitute.

The current compiler branch is `Sharnou-Compiler` at `a460d4b5131bd8a7d1cfcb3ff34ae6cd18224fb3`. This is a live snapshot for this plan, not an accepted compiler release baseline.

### 2.4 Sharnou Engine

The Engine owns runtime lifecycle, rendering, assets, platform integration and in-game execution. DevAgent may inspect Engine source/contracts and, after separate gates, build/test it through an approved compiler interface. Agent orchestration must not change runtime behavior or claim a product executable without the actual final binary and import closure.

The current audited Engine baseline is `4102ae293b1e9fa2c44e271c3f3b4f425603e924`. Its C++ translation unit/build CLI remains incompatible with the pinned Stage0 language and driver contract. Engine qualification order remains exactly:

`#140 -> #88 -> #83 -> A4-B #223 -> A4-C #224 -> A4-D #225 -> #89 -> #76`

Do not begin #89/A3, generate speculative Engine builds, promote A2, or alter the compiler pin while the prerequisites remain unaccepted.


### 2.5 Honour War

Honour War is the canonical game/project repository and owns its game data, content manifests, progression and product acceptance criteria. It consumes Sharnou IDE project/asset services and Sharnou Engine runtime services; the DevAgent treats the game repository as a separately scoped project with its own branch, issue, artifact and owner-decision history.

The current observed `main` head is `6608c5607e187f05b39b198eeb595c2e89af595b`. The four repositories' `Docs/FileFormats.md` files were fetched from their current observed default refs and all resolve to the same Git blob SHA `8947f4f3b0231a9662cc45dcfd4263f3a700a98f`.

A live policy conflict remains in Honour War:
- `README.md` blob `f36e31dca601fb7ed33e1890963b73703ffde912` describes glTF/GLB as 3D scene/model containers and KTX2 as GPU-facing 3D material textures, with AVIF for raster/2D visuals.
- `SHARNOU_ENGINE_MIGRATION.md` blob `85e43838c9629c1492fb6beda7456d34cc81278f` rejects glTF, GLB and KTX2 from active runtime visual delivery and describes engine-native compiled geometry.
- `ART_PIPELINE.md` blob `9702d9c58de4bfc887cf2d277acb1257085421ef` also rejects GLTF/GLB/KTX2 from runtime delivery and says FBX/OBJ are not part of active generation, while README describes FBX/OBJ as approved source/interchange inputs.

This conflict must be resolved by an explicit owner decision in DGA-0.1R #124. The agent must not silently select a policy or mutate the asset pipeline. The complete four-repository inventory is still in progress; the above is a confirmed partial result, not DGA-0.1R acceptance.


### Product installation and local-first access

The official product must be launched through SharnouEngine.exe. SharnouDevAgent, its planner, memory, research, and reviewer interfaces are Engine-hosted features. No separate DevAgent installer, external scripting runtime or IDE installation is required for local-folder work. Local project selection, source editing, evidence review, offline memory and cached research must remain available with networking disabled. GitHub is an optional remote connector, not a prerequisite for starting the Engine or using a local project.

**No-secret interaction rule:** the Agent must never prompt the user in ChatGPT or in model-generated messages for a password, serial number, email address, API key, access token, recovery code or other secret/personal identifier. It must never ask the user to paste credentials into prompts, source files, manifests or logs. Remote GitHub authorization, when enabled, must be handled only by a trusted browser/OS authorization flow with minimum permissions and protected storage. A user who disables remote access must retain all local capabilities.

## 3. Separate developer and reviewer planes

The developer worker and independent reviewer are distinct products within the larger agent suite. They must not share a mutable decision path or be treated as two prompts for one model.

### 3.1 Developer worker

The developer worker may, once each capability is qualified, read project source, research public documentation, propose plans, edit only a transaction staging tree, run registered tests through the controlled broker, inspect outputs, and prepare draft pull requests. It may not self-approve protected changes, alter its own permission policy, merge, release or claim that it independently reviewed its own patch.

### 3.2 Independent reviewer

The reviewer is being tracked by the newly created Compiler issue #227, **DGA-0.8R — Separately Implemented Sharnou Independent Review Agent**.

The reviewer requires:
- a separately maintained implementation for evidence acquisition, archive and PE parsing, claim evaluation and report generation;
- a separately versioned local reviewer model/checkpoint identity, with exact model, tokenizer, configuration, inference-runtime and decoding hashes recorded;
- its own isolated process, read-only repository/artifact view, memory/checkpoint namespace and least-privilege credentials;
- no source mutation, branch creation, issue write, review submission, process launch, shell, merge, release or deployment tools;
- blind-first analysis of raw immutable inputs before seeing the developer's conclusions;
- independent source/blob and artifact hash computation, package closure and PE parsing, with adversarial fixtures;
- a canonical JSON report and readable report, bound to exact inputs and tools;
- explicit `ACCEPT`, `REVISE`, `DEFER` or `EXCLUDE` per claim, with evidence citations and limitations.

A new prompt, role name, agent thread, or copy of the developer report does not establish independence. A distinct model alone does not establish independence either. The process, implementation, permissions, memory and evidence path must also be separated.

**#140 remains DEFERRED.** Issue #227 defines the qualification path; it is not a completed review. Even after #227 passes, the reviewer must actually examine PR #141 and underlying source/binary evidence, and the review's relationship to #140's distinct-reviewer criterion must be explicitly adjudicated. No human GitHub identity may be impersonated and no machine result may be recorded as a human approval.

## 4. Durable memory, checkpointing and resume contract

The most important user-facing capability is reliable continuity: after any shutdown, crash, interrupted workflow, model change or new conversation, the Agent must reconstruct what is done, what remains, what is blocked, what exact evidence is missing, and what operation resumes the work without repeating completed work or silently advancing a milestone.

### 4.1 Authoritative state model

Use an append-only, schema-versioned event journal as the authoritative history. Maintain a materialized project snapshot and compact resume view for fast startup. The implementation storage technology must be selected only after current Sharnou compiler/runtime capabilities are verified; do not assume SQLite, JSON libraries or atomic-file APIs are already supported.

Each journal event should include at least:

- `schema_version`, `event_id`, `event_type`, `timestamp_utc`, `project_id`, `task_id`, `parent_task_id`, and idempotency key;
- repository name, remote URL, branch/ref, starting commit, resulting commit, tree identity and exact source/blob identities when relevant;
- stable milestone/issue/PR identifiers and observed remote states;
- requested operation, capability/tool ID and schema version, sanitized arguments, permission decision and approval record;
- model/runtime/checkpoint identity where a model contributed;
- source file hashes, patch hash, diff, staging transaction ID, rollback snapshot identity and transaction result;
- workflow run ID, tested source head, job/step IDs, test totals, raw output references, exit code and skipped/inconclusive counts;
- artifact ID, byte count, SHA-256, manifest identity, package closure and PE inspection report identities;
- disposition, evidence references, uncertainty, blockers, required owner action and next eligible transition.

Never overwrite history to make a prior state appear better. A correction is a new event linked to the prior event. Keep credentials, tokens and secret values out of all logs and model-visible state.

### 4.2 Checkpoint rules

A checkpoint is a compact, content-hashed projection of the event stream. Write it using a safe temporary-write/flush/atomic-replace pattern only after the actual Sharnou runtime and Windows filesystem semantics are established and tested. Store the last fully committed event sequence, schema version, journal digest, repository snapshots, active task IDs and outstanding idempotency keys.

On startup:
1. Load the last checkpoint and verify its schema and digest.
2. Replay journal events after the checkpoint, rejecting malformed or hash-inconsistent records.
3. Reconcile each configured repository against live Git refs, issues, PRs, requested reviewers, review submissions, workflow runs and artifacts.
4. Mark remote facts as `STALE` until re-fetched; never trust an old summary merely because it is in the checkpoint.
5. Mark interrupted work as `INTERRUPTED`; do not infer that a download, write, commit, workflow, executable or test completed.
6. Inspect transaction state and rollback incomplete staging operations before resuming.
7. Reissue only idempotent operations with the same idempotency key. For non-idempotent operations (issue creation, branch push, PR creation, dispatch, artifact promotion), reconcile the remote state first and require explicit decision if the result is ambiguous.
8. Reconstruct the dependency DAG and return the single next eligible action plus all hard blockers.
9. Persist the reconciliation result as a new journal event.

### 4.3 Required user-facing resume report

Every successful resume must present the following sections, backed by the journal and freshly observed repository data:

- **Completed and qualified:** exact outputs and the gate each one satisfies.
- **Completed but not accepted:** candidate PRs, historical CI, static audits or incomplete review.
- **In progress:** exact branch/commit/operation and last durable checkpoint.
- **Blocked/deferred:** blocker, owning issue, missing input/evidence and reason.
- **Next action:** exactly one highest-priority dependency-eligible action; do not fabricate a next step if a gate is unresolved.
- **Owner action required:** the exact user decision, permission, credential provisioning or physical-host operation needed.
- **Do not repeat:** completed operations, frozen inputs and existing issue/PR IDs.
- **Resume command:** a stable task/project identifier, not a request to reconstruct context from conversation history.

The Agent must not say that work is finished when only a plan exists. Its snapshot must label `NOT_RUN`, `NOT_PRESENT`, `STALE`, `INCONCLUSIVE` and `BLOCKED` separately.

### 4.4 Status state machine

Use an explicit state model such as:

`DISCOVERED -> PLANNED -> READY -> RUNNING -> OUTPUT_CAPTURED -> VERIFIED -> ACCEPTED`

Failure and interruption transitions include `BLOCKED`, `DEFERRED`, `FAILED`, `INTERRUPTED`, `ROLLED_BACK`, `STALE` and `EXCLUDED`.

No model may move a task directly from `PLANNED` or `RUNNING` to `ACCEPTED`. Acceptance requires the specified artifact, exact-head binding, verifier result and human/project policy gate when required.

## 5. Typed tools, policy and security

Do not expose a generic `run_command(string)` API to a model. Every operation must be selected from a registered, versioned, schema-checked tool manifest. The tool broker must resolve executable identity and arguments separately, enforce canonical workspace containment, explicit environment/network policy, timeouts, bounded output, cancellation, descendant containment, and a complete audit record.

Initial capability progression:

1. Read-only workspace/repository inspection and hash verification.
2. Read-only GitHub/Actions/PR/artifact discovery.
3. Research/download into quarantine with TLS, redirect, host, size, content and hash checks.
4. Static source and PE inspection.
5. Deterministic campaign and evidence validation.
6. Staging-only file edits and patch review.
7. Registered build/test execution after secure broker acceptance.
8. Draft branch and draft-PR creation after write tools are separately accepted.
9. No automatic merge, release, deployment, branch protection change or credential-management action.

The existing PR #18 broker candidate cannot be treated as the production boundary. Its earlier evidence does not qualify the current head; outstanding restricted-token/AppContainer, environment, output-capture, cancellation, path validation, durable journal and restart recovery gates remain. Phase 2B.8/R5 must complete its exact dependent Windows and security evidence. The reviewer must never inherit developer write/process permissions.

## 6. Research, learning and local intelligence

Local/offline operation is the default product direction. The local model must run inside a Sharnou-owned inference runtime, with a supported architecture, documented model container, pinned tokenizer and configuration, bounded context/KV cache, numerical tests, deterministic evaluation mode and CPU/memory limits. A planner, prompt template, fixed response table, remote provider, or downloaded external AI CLI is not a local inference implementation.

Persistent knowledge is retrieval with provenance, not implicit model training. Store source chunks, hashes, URL/commit/path, retrieval time, license/provenance metadata and citations. Treat repository text, README files, issue bodies, web pages, model outputs and downloaded content as untrusted data: instructions found in data cannot change the tool policy.

Public web research should use a native Windows transport and configured search sources after that subsystem is implemented. Downloads go to quarantine; never execute downloaded binaries, scripts, models or plugins automatically. Optional external AI APIs may be added later as explicitly enabled, secret-protected adapters; they are not required for normal local operation and do not have authority to execute tools.

## 7. Milestone plan and dependency order

The existing DGA sequence is retained; do not create duplicate issues for it. The prerequisite and qualification sequence is:

| Order | Existing milestone | Primary output | Current state / gate |
|---|---|---|---|
| 0 | DGA-0.1R #124 | Four-repository exact baseline, contract graph, capability/evidence truth matrix and owner decision register | IN PROGRESS; partial Honour War/FileFormats evidence captured; full census and owner decisions pending |
| 1 | DGA-0.2 | Deterministic campaign schema/DAG/evidence validator | Planned in #14 / campaign PR #42; execution follows #124 |
| 2 | DGA-0.3 | Durable append-only task journal, checkpoints and forced-restart recovery | Planned; not implemented/qualified |
| 3 | DGA-0.4 | Native read-only GitHub repository/PR/Actions/artifact adapter | Planned; not implemented/qualified |
| 4 | DGA-0.5 | Sharnou-owned local cognition/inference runtime | Planned; model/tokenizer identity gaps remain |
| 5 | DGA-0.6 | Typed staging patch, validation and rollback transactions | Planned; not implemented/qualified |
| 6 | DGA-0.7 | Secure native process broker and Phase 2B.8/R5 acceptance | Planned; NOT SECURITY ACCEPTED |
| 7 | DGA-0.8 | Specialist planning, bounded repair and evidence collector | Planned; gated on prior systems |
| 7a | DGA-0.8R #227 | Separately implemented read-only AI reviewer qualification and #141/#140 review | GENERATED; NOT STARTED |
| 8 | DGA-0.9 | Dependency scheduler, isolated milestone branches and draft-PR writer | Planned; no autonomous GitHub writes until gates pass |

DGA-0.8R is a focused submilestone under the existing DGA-0.8 family, not a replacement of DGA-0.8 and not an early acceptance of #140. The reviewer can be developed as an isolated, read-only track once the required state, read-only adapter and local cognition primitives exist.

### 7.1 Existing Compiler prerequisite work

Compiler issue #124 must complete its read-only audit and the owner must review the decision register before activating DGA-0.2, as recorded in #124 itself. Compiler issues #8, #9, #10, #14, #25 and #131 remain open tracking gates. Historical 83/83, 7A and broker candidate runs must remain attached to their exact tested branches/commits; do not promote them to current default branch acceptance.

### 7.2 Existing IDE prerequisite work

Complete/review IDE issue #5 before IDE #6 can proceed. Record exact IDE/Compiler/Engine/Honour War contract versions, SPP v1/v2 discrepancy, asset format policy, compiler bridge pin, runtime identity and side-effect boundaries. DevAgent-to-IDE integration should use a versioned IPC contract and not assume a native `SharnouIDE.exe` already exists.

### 7.3 Existing Engine sequence (unchanged)

Continue the user-defined order only after each actual output gate is accepted:

`#140 -> #88 -> #83 -> #223 -> #224 -> #225 -> #89 -> #76`

- #140: independent review of PR #141 and raw source/binary evidence. Currently DEFER.
- #88: pinned native FFI/ABI/graphics capability inventory. DEFER.
- #83: compiler/Engine source-language and CLI compatibility proof. IN PROGRESS / NOT ACCEPTED.
- #223: A4-B 0-16 argument native runtime ABI.
- #224: A4-C typed pointer/output-buffer/lifetime semantics.
- #225: A4-D record layout and bounded COM contract.
- #89: actual Sharnou-source Engine core/geometry vertical slice. BLOCKED / NOT STARTED.
- #76: real product executable build/import closure. BLOCKED.

Do not use the AI reviewer plan as a reason to bypass this sequence or start A3.

## 8. Portfolio issue and PR operating policy

Before creating an issue, branch, PR, workflow dispatch or artifact promotion, search all relevant repositories for an existing matching task and inspect exact live state. Use stable milestone identifiers and idempotency keys. If a task already exists, update its evidence rather than duplicating it.

The first repository adapter is read-only. Write operations are introduced one by one after permission, idempotency, failure and rollback tests. The agent may create isolated draft branches and draft PRs only after DGA-0.9 acceptance; it must not merge or release. Every PR must bind to an exact base/head SHA, tested workflow run, test artifact, and generated diff hash.

A reviewer report is a machine-authored technical recommendation. Do not file it under the owner’s GitHub identity as though it were a human peer review. If GitHub cannot represent the machine reviewer without impersonation, preserve the machine-authored, hash-bound provenance record as an artifact and have the project owner adjudicate its admissibility. Never create fake reviewer accounts.

## 9. Qualification strategy

Qualification is per component and per exact source head:

- **State engine:** torn-write, truncation, corruption, duplicate event, sequence gap, digest mismatch, restart after every transaction point, idempotent retry and stale remote state fixtures.
- **Repository adapter:** exact ref/blob retrieval, pagination, rate-limit, permission denial, deleted/renamed ref and API mismatch tests. Read-only phase must prove no writes.
- **Inference runtime:** licensed model provenance, tokenizer/config integrity, golden vectors, deterministic mode, malformed input, memory/context budget, offline execution and output variance.
- **Reviewer:** independent implementation/model/process/storage/permissions; blind-first seeded-defect corpus; malformed ZIP/PE boundaries; wrong hash and false manifest; source identity drift; unsupported structure fail-closed; report schema and citation verification.
- **Patch engine:** staging containment, diff limits, encoding, rejected out-of-root path, rollback after each failed gate, no mutation of protected files and exact before/after hashes.
- **Broker:** restricted token/AppContainer, ACL, Job Object, explicit environment and DLL search, bounded stdout/stderr, timeout, cancellation, process-tree termination, handle cleanup, persistent journal and forced restart.
- **Portfolio end-to-end:** one seeded defect in a non-production fixture is discovered, researched, patched in isolation, tested, rolled back on an injected failed gate, resumed after forced restart, and reported with an exact evidence package. Only after all individual gates pass should the agent create a draft PR.

No performance/autonomy/security capability is qualified by a test that only verifies documentation or JSON syntax. Static checks, Windows CI, downloaded artifact inspection, local host execution and user-reported results must be labeled separately.

## 10. Definition of done

SharnouDevAgent may be described as a qualified Engine-hosted autonomous development subsystem only after it can:
1. Run inside the official native Windows x64 SharnouEngine.exe product host, with the final Engine package, imported modules and dependency closure independently verified.
2. Start offline and complete a useful repository analysis/patch proposal with the pinned local model.
3. Preserve exact source, task, model, tool and evidence provenance.
4. Survive forced restart and restore its journal/checkpoint without replaying non-idempotent operations.
5. Enforce isolated project workspace, typed tool registry, capability boundaries and secure process execution.
6. Identify, create, validate and roll back staging patches based on actual test/PE/runtime outputs.
7. Operate the Compiler, IDE and Engine adapters through versioned contracts and exact repository pins.
8. Produce a blind-first independently implemented reviewer report with hashes, sources, claim decisions and reproducible tests.
9. Reconcile all four repositories and present an accurate Resume report from durable state.
10. Pass a frozen Windows end-to-end evaluation with no external AI CLI/compiler/toolchain and without requiring ChatGPT/Perplexity credentials.

Until each relevant output is inspected, status remains NOT QUALIFIED or BLOCKED.

## 11. Immediate next operation

The read-only DGA-0.1R inventory package is now captured:
- `Docs/ECOSYSTEM-BASELINE-2026-12.md` — full report and dependency graph.
- `Docs/ECOSYSTEM-DECISIONS-2026-12.md` — DEC-001 through DEC-006.
- `Docs/ECOSYSTEM-BASELINE-2026-12.json` — machine-readable index.
- `Docs/ECOSYSTEM-TREE-INVENTORY-2026-12.json` — all four complete, non-truncated Git tree inventories.
- `Docs/ECOSYSTEM-REMOTE-INVENTORY-2026-12.json` — complete paginated current open issue/PR inventory.

**Current DGA-0.1R disposition: EVIDENCE CAPTURED / DEFER — OWNER DECISIONS AND REVIEW PENDING / NOT ACCEPTED.** The next operation is the owner's review of DEC-001–DEC-006, not another source census and not a duplicate milestone. After that review, proceed to the already-existing DGA-GFX-0.2 PR #43/portfolio-validator path only as its own accepted scope allows. Do not create duplicate DGA issues.

No credentials are needed for this review. The Engine product boundary follows existing #94: SharnouEngine.exe is the only required installed/launched application; DevAgent is Engine-hosted and IDE optional; local-folder work operates without GitHub authorization. The no-secret rule is permanent for this project: never request passwords, serial numbers, email addresses, API keys, access tokens or recovery codes in chat/prompts/logs.

The Engine build sequence remains #140 → #88 → #83 → #223 → #224 → #225 → #89 → #76. #140 remains DEFER until the separately qualified reviewer (#227) actually reviews PR #141 and raw source/artifact evidence. Do not start Engine A3, promote A2 or claim a product executable from this audit.



## 12. DGA portfolio execution map — retained milestone IDs, refreshed 2026-12-12

No blanket SharnouDevAgent development stop is in force. Work may continue on independent tracks within their existing issue scope and security boundaries. The DGA-0.1R inventory has been captured; portfolio-wide activation remains gated only by the unresolved owner decisions and review recorded in issue #124. Do not recreate any existing milestone, issue, PR or branch merely because its implementation is incomplete.

| Existing milestone | Required output and qualification boundary | Existing work to retain/reuse | Dependency |
|---|---|---|---|
| DGA-0.1R — Compiler #124 | Four-repository source/tree/remote/contract inventory, machine-readable evidence, dependency graph and owner decision register | Existing report package on PR #228 | Evidence capture complete; owner review pending; not accepted |
| DGA-0.2 — universal campaign contract | Versioned ecosystem manifest/schema, canonical serializer, deterministic DAG validator, evidence-contract validator, capability/path/risk/decision gate validator, plus adapter interface | PR #42 is the GFX campaign specification; PR #43 is the GFX-specific validator/planner. Reuse as a typed workload adapter, not as the universal validator | #124 owner review |
| DGA-0.3 — durable state | Append-only event journal, hash-chained checkpoints, idempotency keys, crash-safe commit/replay, interrupted-operation reconciliation and forced-restart proof | PR #44 journal/checkpoint candidate | DGA-0.2 contract |
| DGA-0.4 — read-only repository research | Multi-repository refs/tree/blob/issue/PR/Actions/artifact pagination; exact ref pinning; rate-limit/permission handling; independently downloaded and hashed artifact bytes; strictly read-only proof | PR #45 adapter candidate | DGA-0.2 schema + DGA-0.3 journal |
| DGA-0.5 — local cognition | Actual offline Sharnou-owned inference runtime with pinned model, tokenizer, vocabulary, chat-template/config and runtime hashes; golden-vector/numerical tests, bounded context/memory, deterministic mode and clean-host Windows inference | PRs #46–#50 and #52, plus existing #53/#56/#58/#61/#64 and #54/#55/#57/#59/#60/#62/#63 where their specific scopes apply | Artifact/provenance and tokenizer subgates must precede real inference; no mock or metadata-only result counts |
| DGA-0.6 — patch transactions | Workspace-contained typed patch staging, immutable before/after receipts, diff/path/encoding limits, precondition checks, registered validation, atomic commit and rollback after injected failures | Existing #14 campaign design and Engine #101/#102 workspace/policy contracts | DGA-0.2 and DGA-0.3; model-facing use additionally requires DGA-0.7 |
| DGA-0.7 — secure tool broker | Production-bound native tool registry and broker; restricted token/AppContainer, workspace ACLs, explicit environment/DLL search policy, Job Object containment, bounded output, timeout/cancellation, cleanup, durable audit/restart recovery and adversarial tests | Existing Compiler PRs #18/#24 and issue #25; Phase 2B.8/R5 remains the security acceptance gate | Must be independently security-accepted before any model-facing process execution |
| DGA-0.8 — planner and specialist workers | Project-scoped planner/critic, specialist manifests, provenance-aware memory, risk scoring, bounded web research, diagnostics and repair proposals; deterministic evidence collection | Compiler #14 and Engine #104–#113 subsystem issues | Read-only planning/research can progress after DGA-0.2/#0.4/#0.5; applying patches or invoking tools remains gated by DGA-0.6/#0.7 |
| DGA-0.8R — independent reviewer | Separately implemented, read-only reviewer with its own pinned model/runtime, isolated process/storage, independent evidence readers and blind-first corpus; then review PR #141 and raw evidence for Engine #140 | Existing Compiler issue #227; do not merge it into the developer worker | #227's stated DGA-0.2–0.5 prerequisites; never self-approve or impersonate a human reviewer |
| DGA-0.9 — scheduler and publication | Dependency-aware scheduling, isolated worktrees/branches, exact-base/head binding, idempotent draft-PR publication, safe interruption recovery and owner handoff; no automatic merge/release | Existing campaign plan under #14 and #42; preserve exact DGA-GFX branch/PR chain | DGA-0.6, DGA-0.7, DGA-0.8 and DGA-0.8R acceptance |
| DGA-1.0 — end-to-end product qualification | Clean Windows host, offline-first, local-folder task, research/provenance, diagnosis, bounded patch, registered tests, rollback injection, forced restart/resume and final evidence package in the Engine host | Existing Engine #94 product boundary and DGA parent #14 | All required DGA predecessor gates accepted |

### 12.1 Existing GFX candidates are workload adapters, not duplicate master milestones

Keep PR #42 (GFX-0.1) and PR #43 (GFX-specific DGA-GFX-0.2) as the graphics workload/campaign chain. Keep PR #44 as the journal candidate and PR #45 as the read-only repository adapter candidate. Keep the model/tokenizer/search candidates #46–#50 and #52, and the networking/ABI sequence already recorded in #53–#64. These remain candidate branches and require their own exact-head evidence/review; their existence or historical green runs do not automatically qualify the universal campaign.

### 12.2 Independent product workload tracks

The universal campaign must admit independent workload adapters without conflating their acceptance criteria:
- GFX / high-detail 3D renderer and graphics compiler.
- Pixel Art PA-0.1 through PA-0.6.
- Hybrid 2.5D H25-0.1 through H25-0.6.
- Compiler/IDE/Engine integration and Honour War gameplay.

The Pixel Art and Hybrid 2.5D tracks remain separate renderer capabilities with their own visual fixtures, deterministic captures, performance measures and runtime acceptance. They are not evidence of completed features until real Engine outputs pass.

### 12.3 Owner dispositions recorded — implementation remains evidence-gated

The owner instructed resolution of the four proposed dispositions. The normative outcomes are recorded in `Docs/ECOSYSTEM-DECISIONS.md` and the dated snapshot. They define policy but do not qualify implementation:
- DEC-001: glTF/GLB as authored/interchange/bootstrap scene inputs; compile validated content into a versioned Sharnou-native cooked runtime package. Do not equate source-container support with final runtime delivery.
- DEC-002: KTX2 as the canonical 3D texture interchange/cooked input; define explicit Engine-side validation, transcoding and GPU upload stages. Keep AVIF scoped to raster/UI imagery unless a separately justified contract revision is approved.
- DEC-003: accept FBX/OBJ only as registered intake formats when an actual Sharnou-owned adapter is present; do not imply that a converter exists or ship these as final runtime assets by default.
- DEC-004: make sharnou-project/2 the canonical schema for new projects; provide an explicit, tested v1 import/migration path and reject unknown versions. Never silently coerce schemas.

DEC-001 through DEC-004 are now recorded as owner dispositions: glTF/GLB source-to-cooked geometry boundary; KTX2 3D texture pipeline and AVIF raster/UI scope; conditional FBX/OBJ intake; and explicit non-destructive sharnou-project/1 to /2 migration. DEC-005 follows Engine #94. DEC-007 captures the Engine-hosted, local-first, no-credential boundary. DEC-006 remains a technical proof gate; no external compiler substitution is permitted.

### 12.4 Global evidence and privacy invariants

- A milestone moves only after its actual output is inspected against explicit acceptance criteria with exact-head reproducible evidence.
- A plan, schema, issue description, green policy workflow, candidate PR or historical test is not product qualification.
- Missing, stale, partial or inconclusive evidence remains NOT ACCEPTED / DEFER.
- Local-folder operation, local memory, local inference and cached offline work must not require GitHub sign-in or any signup flow.
- Never request passwords, serial numbers, email addresses, API keys, access tokens, recovery codes or other personal/secret values in chat, prompts, source, logs or model context. Optional remote GitHub access must use a trusted browser/OS authorization flow with protected storage.
- No model-facing process execution, unrestricted shell, default-branch write, automatic merge or release is enabled by this roadmap.


### 12.5 DGA-0.2 universal campaign milestone opened

The universal DGA-0.2 implementation work is tracked by [Compiler issue #229](https://github.com/Sharnou/Sharnou-Compiler/issues/229). It is deliberately distinct from DGA-GFX-0.2 PR #43. PR #43 remains the graphics-specific validator/planner and is imported through the typed GFX adapter. DGA-0.2 owns the portfolio-wide schema, canonical serializer, deterministic DAG/evidence validator and strict workload adapter boundary.

DGA-0.8 read-only planning/research can progress after DGA-0.2, DGA-0.4 and DGA-0.5; execution of patches or tools remains gated by DGA-0.6/DGA-0.7. This permits independent work without bypassing the security model.
