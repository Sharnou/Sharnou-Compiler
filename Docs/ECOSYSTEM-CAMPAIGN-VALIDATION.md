# DGA-0.2 — Universal Ecosystem Campaign Validation Contract

**Implementation branch:** devagent/ecosystem-campaign-validator-20261212  
**Parent issue:** https://github.com/Sharnou/Sharnou-Compiler/issues/229  
**Baseline input:** technically accepted DGA-0.1R #124; immutable baseline evidence commit 4c9374764e9d410d9f0996061cc3d54eb75862a4 (current head of its existing PR #228)  
**Implementation scope:** declarative manifest validation, deterministic serialization, dependency-graph validation, and evidence-contract validation only.

## 1. Scope and retained structure

This implementation consumes the existing sharnou.devagent.ecosystem-campaign/1 manifest and schema introduced in PR #228. It does not rename, regenerate, or replace any existing milestone.

The campaign's existing portfolio graph contains:

| Scope | Existing identifiers | Count |
|---|---|---:|
| DevAgent programme | DGA-0.1R, DGA-0.2, DGA-0.3, DGA-0.4, DGA-0.5, DGA-0.6, DGA-0.7, DGA-0.8, DGA-0.8R, DGA-0.9, DGA-1.0 | 11 |
| Graphics compiler / high-detail 3D adapter | GFX-0.1 through GFX-0.8, including GFX-A.1 through GFX-A.3 | 11 |
| Pixel Art adapter | PA-0.1 through PA-0.6 | 6 |
| Hybrid 2.5D adapter | H25-0.1 through H25-0.6 | 6 |
| **Combined validation graph** | **Existing identifiers only** | **34** |

The Engine/IDE/Honour War integration adapter retains its existing external issue and milestone-sequence references. It is a contract linkage, not another copy of the Engine's milestones.

## 2. JSON schema validation

Tools/DevAgent/EcosystemCampaign.psm1 contains a Sharnou-owned JSON Schema subset validator for the exact universal campaign schema and embedded GFX source schema.

Supported keywords currently exercised by these contracts:

$schema, $id, title, description, type, additionalProperties, required, properties, $defs, $ref, const, enum, format, minItems, maxItems, items, minLength, maxLength, pattern, minimum, maximum, uniqueItems, allOf, if, and then.

The validator walks the schema before evaluating the instance. An unrecognized schema keyword, unsupported format, unresolved local reference, or malformed schema node fails closed. It does not silently ignore a keyword it cannot enforce.

This is a documented, bounded implementation of the keyword subset used by the pinned contracts. It is not represented as a general-purpose, standards-complete JSON Schema engine. Execution of the official JSON Schema 2020-12 meta-schema and the PowerShell Core 7.7.1 test suite are separate acceptance evidence and must be reported independently. The workflow downloads the pinned upstream Windows x64 ZIP, verifies its published SHA-256, and executes the suite under that exact PowerShell Core version; Windows PowerShell 5.1 is not the test runtime.

## 3. Canonical serialization and input handling

The canonical serializer applies these rules:

- JSON object property names are ordered with ordinal comparison, independent of current culture.
- Array order is contract-significant and is preserved. Arrays that require uniqueness are checked by the schema; their order is not silently rewritten.
- Output is compact JSON followed by one LF byte.
- UTF-8 output is encoded without a BOM.
- Serialization followed by parse and serialization must produce identical bytes.
- Input is size-bounded, rejects UTF-8 BOMs, rejects malformed UTF-8, rejects malformed JSON, rejects duplicate decoded object-property names before map materialization, and rejects non-standard JSON comments and trailing commas.
- The same strict byte parser is used for both local evidence/campaign files and raw PR/Actions API response bodies; duplicate-key handling cannot silently select a last value.

Git blob SHA-1 calculation is implemented separately from artifact SHA-256 verification. The two digest types are not interchangeable.

## 4. DAG validation

The validator composes the top-level DGA milestones with the embedded GFX source milestones and the PA/H25 adapter milestones. It then applies deterministic Kahn topological sorting. Whenever multiple milestones are simultaneously ready, their identifiers are compared using ordinal sorting.

The graph fails closed for:
- Duplicate milestone identifiers, including collisions between adapters.
- Duplicate dependency edges.
- Missing dependency targets.
- Self-dependencies.
- Cycles.

Disconnected roots are valid and are emitted in stable ordinal order. The graph's existence or a milestone's declared status is not evidence that its implementation exists or is accepted.

## 5. Typed GFX adapter preservation

The gfx-campaign-v1 adapter embeds the exact source manifest and schema snapshots referenced by the existing GFX-specific PR #43:

| Input | Pinned identity |
|---|---|
| PR #43 source head | 9db82798bd3e4f97f16cbfa74baee85687932ce1 |
| GFX source manifest Git blob | 0797f2923ef2daf51d2ee6339111ab2ece7bf381 |
| GFX source schema Git blob | fd2bf0dfd47383dde6751ca4dfa35131e28331fa |

The adapter verifies the eleven source IDs and their order, the embedded source manifest against its embedded source schema, canonical snapshot round-trips, source dependencies, per-milestone allowed paths, Windows evidence requirements, physical-GPU requirements, owner-decision fields, hard-stop fields, and the continuous-improvement policy.

The adapter does not create a new universal copy of the GFX milestone campaign. PRs #42 and #43 remain the existing specialized graphics candidates and remain independently gated. A structural snapshot check is not a live source re-fetch; the validator reports live source re-fetch and external meta-schema execution as NOT_RUN until those operations have actual evidence.

## 6. Evidence contract and readiness

Evidence records are evaluated against separately recorded expected PR reference fields. The versioned evidence bundle carries two separate raw API response snapshots: the current pull-request response and the referenced Actions workflow-run response. Each snapshot includes its exact HTTPS API URL, resource identity, retrieval timestamp, raw UTF-8 response body, and declared SHA-256. The validator recomputes SHA-256 from the supplied response-body bytes, parses the payload, checks its resource identity, and compares the PR base/head refs and SHAs, workflow head SHA, tested commit, and tested head. It performs no network reads itself; the later DGA-0.4 read-only adapter is the planned provider for live snapshots.

A qualifying evidence record also requires a successful workflow run bound to the same exact head, complete non-zero test totals with zero failures and zero skipped tests, required artifact receipt fields with matching SHA-256 declarations, an independent review report bound to the same exact head where required, and explicit owner acceptance bound to that same head. DGA-0.2 checks the artifact receipt envelope; actual artifact download and hashing of payload bytes remain a DGA-0.4 read-only adapter responsibility and cannot be inferred from self-reported digest fields.

The CLI accepts only the versioned `sharnou.devagent.evidence-bundle/1` input envelope. Its companion closed schema constrains PR evidence records, raw PR/Actions snapshots, test totals, artifact receipt fields, review records and owner-acceptance records. Unknown bundle properties fail closed. The bundle is supplied by file; DGA-0.2 performs no network fetch.

The validator distinguishes:

- BLOCKED: a required technical, provenance, policy, or acceptance check failed.
- READY: all predecessor gates are evidence-qualified and no implementation candidate is recorded for the milestone.
- IN_PROGRESS: the exact-head workflow is queued or running.
- NOT_RUN: no workflow evidence has been captured for a recorded candidate.
- STALE: tested head, commit, or current reference differs from the expected exact head.
- INCONCLUSIVE: required workflow/ref information is unknown, malformed, or cannot be classified.
- DEFERRED: at least one predecessor is not evidence-qualified.
- OWNER_REVIEW: technical evidence passes, but independent review/owner source provenance has not been verified.
- ACCEPTED: reserved for a future version that validates every required technical and governance source record.

DGA-0.2's evidence-object validator never returns ACCEPTED from self-reported review/owner receipt fields. Its raw snapshot verifier supports PR and Actions workflow responses only; independentReview and ownerAcceptance are receipt claims, not independently verified GitHub review/comment source records. Even if their declared status, head SHA, URL and digest fields are populated, an evidence record remains OWNER_REVIEW with qualificationBoundary=REVIEW_AND_OWNER_API_PROVENANCE_PENDING. This prevents a caller-supplied evidence JSON from self-certifying a reviewer or owner decision. DGA-0.4's read-only GitHub adapter must add exact raw review/comment API snapshots, recompute their digests, bind them to the same exact head and validate reviewer/owner semantics before a later validator version can mark those evidence records ACCEPTED.

This evidence-record state is distinct from the DGA-0.2 implementation milestone's own acceptance. DGA-0.2 technical disposition is based on its predecessor's recorded technical acceptance, exact-head implementation evidence, and independent review of PR #230. This technical classification does not manufacture a human review or require a signature-style owner receipt. Merge, release, or any elevated execution authority remain separate controlled actions. DGA-0.2 does not depend on DGA-0.4. DGA-0.4 remains the later provider for verifying raw review/owner provenance on future evidence records; the retained DGA-0.2 → DGA-0.3 → DGA-0.4 milestone DAG therefore remains acyclic.

An open PR, green status badge, manifest status, SHA-256 value by itself, or a test report without exact-head binding cannot yield ACCEPTED.

DGA-0.1R #124 has a recorded technical disposition of ACCEPT as of 2026-12-13. Its final baseline evidence is pinned to PR #228 head 4c9374764e9d410d9f0996061cc3d54eb75862a4, with the report, remote inventory and index carrying the verified ancestry analysis and updated hashes. This is technical acceptance of the audit deliverables, not a PR merge or runtime qualification. DGA-0.2's own technical disposition remains gated by its current-parent exact-head Windows evidence and independent review of PR #230. The OWNER_REVIEW state described above applies to evidence records evaluated by DGA-0.2, not to the DGA-0.2 implementation milestone itself.

## 7. Execution and security boundary

DGA-0.2 is a validator and planner. Its module and entry point do not launch processes, invoke a shell, make network requests, patch workspaces, dispatch workflows, write branches, or mutate default branches. They do not download or execute binaries. They do not request credentials, email addresses, serial numbers, signup, or secrets.

The manifest's policy continues to require:
- Model-facing process execution: DISABLED.
- Autonomous GitHub writes: DISABLED.
- Direct default-branch writes, arbitrary commands, automatic merge and release: disabled.
- Offline local workspace operation without GitHub authorization or signup.
- Exact-head evidence, independent review where specified, and explicit owner acceptance.

The Windows workflow is read-only with respect to repository source: it checks out the branch, runs the local validator tests, and uploads a test-summary artifact. It does not modify or merge the repository.

## 8. Qualification status — 2026-12-12 (historical snapshot; superseded by the 2026-12-13 exact-head refresh)

Exact tested candidate head: a09b84d4ab30fcf3cf726dbd5eca528ef72db5ba.

- Windows GitHub Actions run [48984685154](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/48984685154) completed successfully on that exact head.
- PowerShell Core 7.7.1 was installed into the ephemeral runner from the official Windows x64 LTS ZIP; archive SHA-256: 8f4c3878c8da9a5a599c23294fd585ab3c4269a4ec140cf18b7904cdca132a48.
- Regression suite: 116 passed, 0 failed, 116 total.
- CLI end-to-end validation passed; generated report was valid, array shapes were preserved, and execution remained disabled.
- Artifact: [16620952637](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/48984685154/artifacts/16620952637), ZIP SHA-256 7c802b4de5613d05d27982c4e6961330fe4034bc54fcc5ba29c7bdcc506dad83.
- The same workflow independently rehashed all nine DGA-0.1R baseline artifacts from a separate checkout of the baseline branch; byte lengths, SHA-256 and Git blob SHA-1 all matched the baseline index.

Still NOT RUN: official JSON Schema 2020-12 meta-schema execution and live GFX source re-fetch. Actual artifact payload-byte download/re-hash is reserved for DGA-0.4. Independent review and owner-acceptance API source records are not yet verified; therefore evidence status remains OWNER_REVIEW and no milestone is marked ACCEPTED. No Compiler/IDE/Engine/game product build, native runtime or GPU result is claimed.


## Generated next issue wrappers — 2026-12-12

The retained milestone IDs and dependency order are unchanged. Missing issue wrappers were added for:
- DGA-0.3 — issue #231, reusing existing PR #44 only as a candidate.
- DGA-0.4 — issue #232, reusing existing PR #45 only as a candidate.
- DGA-0.5 — issue #233, retaining PRs #46–#50/#52 and supporting issues #53–#64.

The baseline evidence snapshot's 160 open issues is a point-in-time capture. The subsequent creation of #231–#233 brings the current live count to 163; the baseline snapshot remains immutable at 160.
