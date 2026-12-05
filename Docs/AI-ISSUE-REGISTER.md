# AI Issue Register - Sharnou Compiler

**Last reviewed:** 2026-12-05
**Live session tracker:** [Issue #8 - AI Development Plan and Live Session State](https://github.com/Sharnou/Sharnou-Compiler/issues/8)

This register separates active blockers from historical findings. Do not close an issue or mark a risk resolved without the stated evidence.

## Active blockers

## H.4.0-E.3.6.3 — Active source-evidence blockers (2026-12-03)

### B4 — Intel EDC discovery ledger is complete as a ledger, but source coverage is PARTIAL

- A3.4.1-C route workflow `47105806491` completed on exact source head `d9e63fee5750f4cc25394a831423c03c0e634eb1`; route tests 23/23. It found 9 independently verified public EDC pages, 4 independently byte-matched PDFs, 5 pages without exposed PDF endpoints, one unpinned direct-PDF route (636674), nine candidates without a confirmed public page and confidential hard block 631123.
- Pinned metadata artifact: `15720895110`, 4,471 bytes, SHA-256 `bbbc503b33c26d0eb8191887b588e7847a5d9ecf25e2315b5703c6841b93c85e`.
- Canonical source register remains 26/46 overall documents and 15/35 numeric candidates byte-pinned; 20 candidates remain blocked. Do not add the four route results to canonical counts until the D artifact reconciliation and subsequent cover/revision/errata work has independently established document identities.
- A3.4.1-D is QUALIFIED on exact head `5f6c5612d0b097d7ee775ef0558413870cbe2597` (Windows run 47113954401/job 144279790103). Route artifact 15720895110 was independently downloaded and ZIP-hash checked (4,471 bytes; SHA-256 `bbbc503b33c26d0eb8191887b588e7847a5d9ecf25e2315b5703c6841b93c85e`). Its ten candidate rows reconciled and output artifact 15722398361 was uploaded (1,752 bytes; SHA-256 `4e866b49bb38a75b4ce53e006c06bc6331aa5eda0e7bf6122455931400bff1d3`). The 24/24 regression suite passed. This closes the route-evidence integration subgate only; keep the broader Intel source-coverage blocker active because 20 candidates remain blocked, the five page-only records lack PDF endpoints, the direct-PDF legacy record is unpinned, and the catalog/errata scope is incomplete.
- The former owner-acceptance dependency is superseded by R3 evidence-only governance. Do not create an OWNER_ACCEPTED event.


### B1 - Frozen 83-case M1-M6 baseline not integrated/provenance-qualified on the default branch

- Tracking issue: [#9 - Restore and pin the exact frozen 83-case Milestone 1-6 regression baseline](https://github.com/Sharnou/Sharnou-Compiler/issues/9).
- Current default HEAD: `66f44eaa354df93e373b02d81ccced002b3ec56a`; `Tests/BaselineM6/manifest.json` is absent from default (GitHub contents API 404).
- PR #6 remains OPEN / UNMERGED at `9dfe1bc09685a6f7deb9d29b5192b1aae0686039`; compare is DIVERGED, 15 commits ahead / 73 behind current default. Do not merge or rebase it automatically.
- Exact-head Windows run [44700641397](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44700641397) passed 83/83; [44700641419](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44700641419) passed Stage 7A 23/23 on the same PR #6 head. The suite inventory is Stage 2 25, Stage 4 20, PE verifier 4, Stage 5 25, Stage 6 9. The runner does not publish an aggregate positive/negative split.
- The PR #6 manifest says `members_verified_against_original_sha256_manifest: true`, but its runner verifies the compressed payload and member hashes embedded in that payload; it does not open/parse the original `SHA256SUMS.txt`. The original ZIP and original manifest are not among PR #6's five changed paths. The Stage 2 legacy `if` negative is also adapted into a positive in a temporary harness; the archived payload/script remain unchanged.
- The separate R25-R4 archive comparison (SHA-256 `CA01AEACB2E35C6E8039E58F15202A01399DAEA3E0A24E7B4D357772C8EF1274`) remains NOT RUN.
- PR #18's current head is `ffd6dc9bd7ea086d01d79d89b7675629e41f6ada`, 203 ahead / 18 behind; its older 83/83 evidence belongs to an earlier head and is not current-head qualification.
- **Status: WINDOWS CI PASS ON OPEN PR #6; DEFAULT BASELINE ABSENT; ORIGINAL-MANIFEST AND R25-R4 PROVENANCE GATES OPEN.** Keep issue #9 open.

### B2 - User-local Milestone 7A acceptance not yet recorded

- Tracking issue: [#10 - Milestone 7A native control-flow verification](https://github.com/Sharnou/Sharnou-Compiler/issues/10).
- Default-branch Windows run [46366900353](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46366900353), job `windows-stage7a` / `141674577333`, passed 23/23 on exact HEAD `66f44eaa354df93e373b02d81ccced002b3ec56a`.
- Stage 7A accounting: 8 positive runtime cases, 12 negative parser/type diagnostics, and 3 instruction-presence checks. The instruction checks do not decode/validate rel32 branch destinations.
- PR #6 run [44700641419](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44700641419) also passed 23/23 on the same feature-branch head as the 83-case run.
- **Status: DEFAULT WINDOWS CI PASS 23/23; USER-LOCAL WINDOWS ACCEPTANCE NOT REPORTED.** Keep issue #10 open.

### B3 - Self-hosting, 7B implementation and autonomous DevAgent gates remain incomplete

- Compiler scope 7B-7E is USER-APPROVED in section 12 of `Docs/AI-DEVELOPMENT-PLAN.md`; this does not accept an existing PR or authorize this automation to write source, dispatch workflows, or merge.
- PR #5 remains OPEN / UNMERGED at `0b8dee87b699eabcaaac37f111686231fb29a82c`, 2 ahead / 73 behind and diverged from current default. Historical run [44693097619](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44693097619) passed Stage 7A 23/23 and Stage 7B 32/32 (15 positive, 13 negative, 4 instruction checks), but did not run the 83-case baseline. Do not merge/copy this stale candidate automatically.
- The bounded 7B proposal is a 39-case suite (20 positive, 15 negative, 4 instruction checks) and a 145-result same-head gate (83 baseline + 23 Stage 7A + 39 Stage 7B). Add four dynamic-variable-left AND/OR skip/evaluate cases, Boolean function argument/return rejection, a three-level nested-loop target case, and rel32 target validation. The reviewed dynamic-left constant evaluator conservatively checks the RHS because it may be reached at runtime; no runtime short-circuit defect was proven.
- PR #7 remains OPEN / DRAFT at `ac3849800412b1208acb540ef090ffb3ac0455ca`, 9 ahead / 73 behind. Run [44758761226](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44758761226) built and ran a native test orchestrator (SHA-256 `9F128ED96972858B13C763B4324813B3D6A1970737F2403C10C70717CE947341`, process exit 0, artifact 14654214120); it explicitly reports native self-hosted `SharnouCompiler.exe` as NOT YET IMPLEMENTED.
- PR #18 remains OPEN / DRAFT / UNMERGED at `ffd6dc9bd7ea086d01d79d89b7675629e41f6ada`; the process-broker/security candidate is not accepted at this current head. Local inference, durable AI worker/checkpoint/recovery, Windows-host deployment, and restart proof remain absent. Model-facing process execution remains DISABLED.
- **Status: 7B SCOPE APPROVED / IMPLEMENTATION PENDING; NATIVE TEST ORCHESTRATOR WINDOWS CI PASS; AUTONOMOUS AI AGENT NOT IMPLEMENTED.**

## Historical / carry-forward issues

### H1 - R26.0 baseline and Windows x64 ABI audit

- Tracking issue: [#1 - R26.0: Pin R25-R4 baseline, replay 83-case regression, and audit Windows x64 ABI](https://github.com/Sharnou/Sharnou-Compiler/issues/1); H.4.0 reconciliation: [#58](https://github.com/Sharnou/Sharnou-Compiler/issues/58).
- PR #60 H.4.0-B remains OPEN / DRAFT / UNMERGED at `50f2503a6fb0c368b60b6c76ae99808cf16f129f`. Runs [46233908168](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46233908168) and [46233928116](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46233928116) passed H.1/H.2/H.3 plus inherited 198 cases (266/266), stack-probe/unwind 6/6, and named runtime ABI/instruction checks.
- H.4.0-D OS `RtlLookupFunctionEntry` / `RtlVirtualUnwind` execution remains NOT RUN; H.4.0-C signature-driven register-plus-stack API marshalling remains incomplete; H.4.0-E baseline provenance and H.4.0-F same-head combined qualification remain open.
- PR #18 current head `ffd6dc9bd7ea086d01d79d89b7675629e41f6ada` is 203 ahead / 18 behind; earlier ABI/broker Windows runs cited in its history are on an earlier head and do not qualify the current head.
- **Status: PARTIAL WINDOWS CI PASS ON OPEN DRAFT CANDIDATES; FULL ABI ACCEPTANCE OPEN.** Keep issue #1 open.

## Resolved user-reported milestones

The user reported end-to-end Windows success for Milestones 1-6. The summary and evidence classifications are in [AI-SESSION-STATE.md](AI-SESSION-STATE.md) and the complete accepted sequence is in [AI-DEVELOPMENT-PLAN.md](AI-DEVELOPMENT-PLAN.md). These entries are not independently revalidated by this register.

## Issue handling rules

1. Every actionable compiler, linker, PE verifier, ABI, runtime, Engine, or test defect gets a GitHub issue with reproduction, expected/actual behavior, exact file/commit, scope, and acceptance tests.
2. When an issue is repaired, link the fixing commit/PR and test evidence; do not close it solely because source changed.
3. Preserve unrelated issues and frozen baselines.
4. Update this register and the live status issue after every AI generation/repair session.
5. Distinguish user-reported success, static inspection, Windows CI success, not-run, and blocked states.


## Live pull request and CI review - 2026-11-20

### B1 status update - 83-case Milestone 6 baseline

- Tracking issue: [#9](https://github.com/Sharnou/Sharnou-Compiler/issues/9).
- PR #6 is open on `automation/restore-m6-83-regression`, head `9dfe1bc09685a6f7deb9d29b5192b1aae0686039`.
- PR #6 records original Milestone 6 package SHA-256 `0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164`.
- Windows Actions run `44700641397` succeeded; PR evidence reports Stage 2 25, Stage 4 20, PE verifier 4, Stage 5 25, Stage 6 9 = **83/83**.
- The PR preserves archived suite files/fixtures and uses a temporary compatibility adapter for the old Stage 2 `if` negative fixture, which is now a supported construct.
- **Current status: WINDOWS CI PASS ON OPEN FEATURE BRANCH; NOT YET INTEGRATED INTO DEFAULT BRANCH.** Keep issue #9 open until reviewed/integrated and the default branch has the reproducible baseline.

### B2 status update - Milestone 7A

- Tracking issue: [#10](https://github.com/Sharnou/Sharnou-Compiler/issues/10).
- Implementation commit: `943d24d857b89b9b30a426c8fb4025c05413d6a8`.
- Current default branch HEAD: `fc015ba925c001e1f647f3897736f6f4bd64f0dc`.
- Windows Actions run `44813123428` succeeded on `windows-latest`, including encoding validation and the Stage 7A test entry point. The suite declares 8 positive, 12 negative, and 3 instruction checks (23).
- **Current status: WINDOWS CI PASS; USER-LOCAL ACCEPTANCE NOT RECORDED SEPARATELY.** Keep evidence classifications distinct.

### B3 status update - self-hosting / 7B

- PR #5 proposes Boolean values, short-circuit logical operators, break/continue, and nested returns; branch `automation/milestone-7b-boolean-loop-return`; head `0b8dee87b699eabcaaac37f111686231fb29a82c`.
- Windows CI run `44693097619` succeeded; PR reports Stage 7A 23/23 and Stage 7B 32/32.
- PR #5 is open and unmerged. Its additional language semantics are **proposed, not user-accepted by this review**. Do not merge or describe them as accepted scope without the user's decision.
- Native self-hosting remains NOT DEMONSTRATED.

### Open pull requests reviewed

- PR #4: full compiler/Engine roadmap and scheduled validation proposal; open/unmerged.
- PR #5: Stage 7B Boolean/control-flow extension; open/unmerged; Windows CI success.
- PR #6: frozen 83-case baseline restore; open/unmerged; Windows 83/83 pass.
- PR #7: native SharnouDevAgent test orchestrator; draft/open; Windows CI run `44758761226` succeeded through build, execution, regression run, and artifact upload. This utility is not an AI source-generating agent.

### Automation and persistence policy

Two enabled task automations are relevant: daily `Sharnou DevAgent Progress` and weekly `Advance Sharnou Stack`. Their prompts are being updated to read `AGENTS.md`, `AI_START_HERE.md`, the plan/state/issue register, README, and current GitHub issues/PRs before work; then persist session outcomes and issue status after each scheduled run. Three legacy Honour War daily-upgrade tasks remain disabled.

The repository read-first instruction and per-session update rule remain mandatory for manually started AI work. The current connector does not provide an every-chat-turn event trigger or GitHub Projects V2 board mutation; use the versioned Markdown plan map and GitHub Issues as the authoritative roadmap/status system. Do not claim immediate background synchronization between arbitrary chat turns.


## Live status review - 2026-11-20 22:49 Africa/Cairo

- **B1 / Issue #9 remains BLOCKED for the default branch.** PR #6 is open/unmerged on automation/restore-m6-83-regression, head 9dfe1bc09685a6f7deb9d29b5192b1aae0686039. Its Windows CI reports 83/83 and preserves archive SHA-256 0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164; this is feature-branch CI evidence, not default-branch integration.
- **B2 / Issue #10 remains open for M7A acceptance evidence.** Implementation is present; Windows Actions run 44813123428 is WINDOWS CI PASS. The user has accepted the 7A scope, but has not yet reported a separate local 7A run. Do not mark user-local runtime acceptance.
- **B3 / self-hosting remains blocked by B1/B2 and the required language-gap audit.** No native self-hosted SharnouCompiler.exe is demonstrated.
- **H1 / Issue #1 remains a carry-forward ABI audit.** Recheck unwind metadata, large-frame stack probing, nonvolatile register/stack/argument probes, and generic checked higher-arity Windows API marshalling against current compiler source; these are historical findings, not reproduced failures in this session.
- PR #5 (7B semantics) remains open/unmerged and is not user-accepted scope. PR #7 remains a draft test orchestrator, not an AI source generator. PR #4 remains an open roadmap proposal.
- No new compiler defect was found or newly reproduced; no new source issue was created in this governance-only session.


## Live audit update - 2026-11-21 08:43 Africa/Cairo

### B1 / Issue #9 - frozen 83-case baseline

- PR #6 remains open and unmerged at `9dfe1bc09685a6f7deb9d29b5192b1aae0686039`; GitHub reports it mergeable. Run `44700641397` passed Stage 2 25/25, Stage 4 20/20, PE verifier 4/4, Stage 5 25/25, and Stage 6 9/9 (83/83). Run `44700641419` passed Stage 7A 23/23 on the same PR head.
- PR #6 changes only the five baseline/runner/workflow paths. Its compiler, verifier, Stage 7A test, and Stage 7A workflow blob SHAs are identical to the current default branch. Thus 83 + 7A have passed on one feature-branch commit, but the default branch still lacks the restored baseline files.
- The 83-case log contains 36 positive and 47 negative cases by case intent (not a manifest field). One historical Stage 2 negative `if` case is run as a positive in a temporary adapter; the archived source and fixture remain hash-checked and unchanged.
- The payload SHA and embedded member hashes are verified. The original SHA256SUMS digest is recorded but the runner does not independently load that source manifest. The file-by-file comparison against the separate R25-R4 archive remains pending.
- **Status: WINDOWS CI PASS ON OPEN FEATURE BRANCH; DEFAULT-BRANCH INTEGRATION AND R25-R4 COMPARISON PENDING.**

### B2 / Issue #10 - Milestone 7A

- Default-branch run `44813123428` passed 23/23 at `fc015ba925c001e1f647f3897736f6f4bd64f0dc`; the current branch's compiler/verifier/test/workflow blobs are unchanged from that tested commit.
- PR #6 run `44700641419` also passed 23/23 on the same commit as the 83-case run `44700641397`.
- Inventory: 8 positive runtime cases, 12 negative parser/type cases, and 3 aggregate instruction/branch checks. The user has not reported a separate local 7A run.
- **Status: WINDOWS CI PASS; USER-LOCAL 7A ACCEPTANCE NOT REPORTED.**

### B3 / 7B proposal and self-hosting

- PR #5 remains open/unmerged and unaccepted: `0b8dee87b699eabcaaac37f111686231fb29a82c`; run `44693097619` passed Stage 7A 23/23 and Stage 7B 32/32 (15 positive, 13 negative, 4 instruction checks). It has not been run with the 83-case baseline.
- PR #5 static review finds the intended Boolean typing, precedence, short-circuit branches, innermost loop target stack, and nested return lowering. Expand tests for dynamic-left short-circuit side effects, outer-loop continue while nested, deep logical branch fixups, and Boolean function argument/return rejection. Add standalone `.sharnou` examples and a same-commit 83 + 23 + 32 CI gate before acceptance.
- PR #7 remains a draft native test orchestrator, not an autonomous AI source generator. Run `44758761226` built and ran its native executable with exit code 0; it launches PowerShell tests and explicitly reports native self-hosted SharnouCompiler.exe as not implemented.

### H1 / Issue #1 - current-source ABI re-audit

- Current compiler SHA-256: `c97bd0c4d9ad94b1b4855bbdcd6f843f563f75b35771106ae8976cae2bbda250`; verifier SHA-256: `953a20c2274eee42eee2523c5608fd48e6dc574e4b5465464e910db560d55179`.
- `Stage0/SharnouCompiler.ps1:1305-1316` permits frames up to 0x100000 and emits `push rbp; mov rbp,rsp; sub rsp,imm32` with no `__chkstk` or per-page probe. The PE header sets `SizeOfStackCommit=0x1000` at line 1555.
- The linker emits exactly `.text`, `.rdata`, `.idata`, and `.reloc`; it populates import and relocation directories but not the PE exception directory. No `.pdata` / `.xdata` is emitted. This is **REPOSITORY PRESENT / STATIC REVIEWED**, not a runtime crash reproduction.
- No nonvolatile-register sentinel, unwind, or large-frame runtime test was executed in this run. Higher-arity Windows API marshalling remains manually emitted rather than signature-driven.
- **Status: ABI ACCEPTANCE BLOCKED pending explicit unwind/stack-probe/runtime validation.**

No compiler, verifier, examples, tests, build scripts, or PR branches were changed in this session. Only status documentation and issue bodies are updated.


## Scheduled compiler audit - 2026-11-21 09:11 Africa/Cairo

### B1 / Issue #9 - baseline and Milestone 7A reconciliation

- Default branch HEAD at audit start: `b46e81b3e9643c1c4be8f8c615a79be329779346`; Windows run `44878709265` passed Stage 7A 23/23 on that exact commit.
- PR #6 remains open/unmerged at `9dfe1bc09685a6f7deb9d29b5192b1aae0686039`. Windows runs `44700641397` (83/83) and `44700641419` (7A 23/23) both succeeded on that same PR head. Compiler/verifier/7A test/workflow blobs match default; five baseline paths remain PR-only.
- The 83-case polarity split is 36 positive / 47 negative by case-intent classification; the manifest records only suite totals. Payload and embedded member hashes are checked; original SHA256SUMS is recorded but not independently re-read by the runner. R25-R4 file-by-file equivalence remains pending.
- **Status: WINDOWS CI PASS ON OPEN FEATURE BRANCH; DEFAULT-BRANCH BASELINE INTEGRATION PENDING.**

### B2 / Issue #10 - M7A

- Default HEAD `b46e81b3e9643c1c4be8f8c615a79be329779346`, run `44878709265`: 8 positive, 12 negative, 3 instruction checks; 23/23. PR #6 same-head run `44700641419` also passed 23/23.
- **Status: WINDOWS CI PASS; USER-LOCAL M7A ACCEPTANCE NOT REPORTED SEPARATELY.**

### B3 - 7B candidate blocker

- PR #5 remains open/unmerged/unaccepted. Its run `44693097619` passed 7A 23/23 and candidate 7B 32/32, but did not run the 83-case baseline.
- Static review found a short-circuit validation defect at candidate compiler lines 322-326: when the left logical operand is dynamic, compile-time constant evaluation still traverses the right operand and can reject a division-by-zero expression even when the runtime left value should skip it. Existing tests cover constant-left short-circuit only.
- Add dynamic-left short-circuit tests, deeper nested loop-target tests, Boolean function ABI rejection tests, nested return-path cases, .sharnou examples, and rel32 target decoding. Keep PR #5 as proposal only; do not merge or copy it without user acceptance.

### H1 / Issue #1 - ABI carry-forward

- Unwind metadata, large-frame stack probes, nonvolatile-register/stack/argument probes, and generic checked Windows API marshalling remain unresolved. No ABI runtime test was executed in this run.
- **Status: REPOSITORY PRESENT / STATIC REVIEWED; ABI acceptance remains BLOCKED.**

No new GitHub issue was created because the 7B finding is confined to an unaccepted existing proposal and is recorded against PR #5. Issue #9 and #10 remain open; their status has not changed.


## Scheduled compiler and DevAgent audit - 2026-11-22 08:46 Africa/Cairo

### Repository and PR state

- Repository: `Sharnou/Sharnou-Compiler`; default branch: `Sharnou-Compiler`.
- Default branch HEAD at audit start: `25bc8aac1370b1d6024ae538956c49a6bbba4f07`. Repository metadata confirms the default branch name. The latest commit list shows this as the branch tip.
- PR #6 remains open and unmerged at `9dfe1bc09685a6f7deb9d29b5192b1aae0686039`, branch `automation/restore-m6-83-regression`. GitHub now reports `mergeable=false`. Compare against current default: PR branch 15 commits ahead and 19 behind; merge base `352c65e05524d494970b2d8b52b7089d12d19435`. The PR still adds five baseline/runner/workflow paths. Its compiler, verifier, Stage 7A test, and Test.ps1 Git blobs exactly match current default. Do not merge or rewrite this branch automatically.
- PR #5 remains open/unmerged at `0b8dee87b699eabcaaac37f111686231fb29a82c`, branch `automation/milestone-7b-boolean-loop-return`; GitHub reports `mergeable=false`. Compare against current default: 2 commits ahead and 19 behind, same merge base `352c65e05524d494970b2d8b52b7089d12d19435`. It changes the compiler, Test.ps1, and Stage 7B tests only. It remains an unaccepted proposal.
- PR #7 remains open/draft at `ac3849800412b1208acb540ef090ffb3ac0455ca`, branch `automation/sharnou-dev-agent-native`; GitHub reports `mergeable=false`. It remains a native test orchestrator proposal, not an AI source-generating agent.
- PR #4 remains open/unmerged; PR #2 remains open/unmerged; PR #3 is merged. No PR was modified or merged in this run.
- Issues #1, #8, #9, and #10 remain open.

### Windows Actions evidence

- Default branch run [44880127825](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44880127825): job `windows-stage7a`, conclusion `success`, checked out default HEAD `25bc8aac1370b1d6024ae538956c49a6bbba4f07`. Source encoding passed; Stage 7A logged 23 passed, 0 failed, 23 total; Stage 7A result PASS; Combined result PASS. Source files were unchanged by this documentation-only commit.
- PR #6 run [44700641397](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44700641397): job `windows-m6-83`, conclusion `success`. Logs show Stage 2 25/25, Stage 4 20/20, PE verifier 4/4, Stage 5 25/25, Stage 6 9/9, and historical baseline PASS (83/83).
- PR #6 run [44700641419](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44700641419): job `windows-stage7a`, conclusion `success`; Stage 7A 23/23 and Combined result PASS. Both PR #6 runs are associated with the same current PR head `9dfe1bc09685a6f7deb9d29b5192b1aae0686039`.
- PR #5 run [44693097619](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44693097619): job `windows-stage7a`, conclusion `success`; Stage 7A 23/23 and proposed Stage 7B 32/32 (15 positive, 13 negative, 4 instruction checks). It did not run the 83-case baseline.
- PR #7 run [44758761226](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44758761226): job `windows-stage7a`, conclusion `success`; Stage 7A ran 23/23, then the native DevAgent repeated the Stage 7A suite, confirmed child exit code 7 propagation, reported its own process exit code 0, and uploaded artifact ID `14654214120`. This is a Windows CI test-orchestrator result only.
- The 83-case intent split is recorded as 36 positive / 47 negative by case classification; the manifest itself records suite totals only. No new Windows workflow was dispatched.

### Source identity and static review

- Current default compiler blob: `ee01ef77b068df5d149934fbf463c43b34c54bf3`; recorded SHA-256 remains `c97bd0c4d9ad94b1b4855bbdcd6f843f563f75b35771106ae8976cae2bbda250`.
- Current default PE verifier blob: `3606b57920043882a2277ad41fd0e0578156944a`; recorded SHA-256 remains `953a20c2274eee42eee2523c5608fd48e6dc574e4b5465464e910db560d55179`.
- Current Stage 7A test blob: `80d8df1c9a6da7c8fb6f2b414c2929f07ba44804`; recorded SHA-256 remains `ffd8a3518d8fc943adb97e319a29a8822d4e5c409226597d0010b40da23eae05`. Test.ps1 blob is `699eb04aefdf1149aa5807107ce351f8c2aae676`; workflow blob is `2b982f0165495854b52d346637e457932a5b0271`.
- PR #6 baseline runner blob: `1bc252b197ba244ea9910ad67b4b8b3cd141138d`; manifest blob: `bbf9a2beb87b84bb51261a28268247d96419424c`; baseline workflow blob: `c6a27e24a7d0bad9eaf554bb59c1d81e0f865c47`. The manifest pins the original M6 archive SHA-256 `0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164` and bundle SHA-256 `3dd1d7417874159c0bc625edbbc1e8cee1ae7d8a6ea42f30b4dd80ba92102748`. The runner validates the bundle and embedded member hashes; it does not independently read the original `SHA256SUMS.txt`, despite the manifest's provenance boolean. File-by-file comparison against the separate R25-R4 archive remains NOT RUN.
- PR #5 compiler blob: `e884d5223bad5e8fdbb048c5414bc547c4d22ada`; Stage 7B test blob: `0c0bdbf2b8ec23b1445329b86d9d94b8653e7aed`. The suite contains 15 positive, 13 negative, and 4 instruction checks.
- Static ABI comparison found the candidate's `Emit-CallFunction`, `Set-FrameSize`, `Emit-Prologue`, and `Emit-Epilogue` unchanged from default. The Windows x64 calling convention and stack-frame layout were not changed by PR #5. Issue #1's unwind metadata, large-frame stack probing, nonvolatile-register/runtime probes, and generic higher-arity API marshalling remain unresolved.
- PR #5's logical code generation uses TEST plus JZ/JNZ short-circuit branches and the existing rel32 fixup pass. Its loop emitter pushes/pops the innermost loop target in a try/finally block. The current machine-code checks search for opcode byte patterns but do not decode and validate every rel32 target.
- **Correction to the 2026-11-21 note:** `Get-ConstantValue` at candidate lines 322-326 evaluates the RHS subtree when the logical left operand is not a compile-time constant. This is static constant-arithmetic validation, not runtime evaluation of the RHS. Because a dynamic left operand can make the RHS reachable, rejecting a constant divide-by-zero in that RHS can be a deliberate fail-closed compile-time policy. The prior note overclassified this as a confirmed short-circuit defect. No runtime defect was reproduced. The actual test gap is that all current short-circuit side-effect cases use constant left operands; add dynamic-variable left operands for both skip and evaluate paths before accepting 7B.
- Additional Stage 7B coverage gaps: explicit negative tests for Boolean function arguments and Boolean return values (the current function ABI is integer-only); dynamic-left AND/OR side-effect tests; and a bounded rel32 target decoder checking branch destinations against emitted .text labels. The existing nested-loop positive does exercise innermost break/continue behavior. Return-path analysis is conservative and does not prove that a loop always returns; current positive loop-return coverage includes a fallthrough return.

### Native compiler and DevAgent state

- Native self-hosted `SharnouCompiler.exe`: NOT BUILT / NOT RUN.
- PR #7 native `SharnouDevAgent.exe`: WINDOWS CI PASS as a test orchestrator only; artifact ID `14654214120`; process exit code 0. It checks workspace files, tests child exit-code propagation, and launches PowerShell Stage 7A tests. It does not generate or edit source.
- Autonomous AI source generation, persistent worker/checkpoint/recovery, Windows-host deployment, and restart/runtime proof: NOT IMPLEMENTED / NOT RUN.

### Changes and next bounded task

- Status-only documentation changes: this issue register and the session-state file. No compiler, verifier, examples, tests, build scripts, workflows, Engine, IDE, or game source changed. No PR was created, modified, rebased, or merged; no workflow was dispatched; no local Windows build/test was run by the assistant.
- Evidence classification: M1-M6 remains USER-REPORTED WINDOWS PASS; default 7A 23/23 and PR #6 83/83 plus 7A 23/23 are WINDOWS CI PASS; PR #5 7B 32/32 is WINDOWS CI PASS on an unaccepted, stale proposal branch; PR #7 is WINDOWS CI PASS as a test orchestrator; 7B source observations are REPOSITORY PRESENT / STATIC REVIEWED; native self-hosting and autonomous AI agent are NOT RUN / NOT IMPLEMENTED.
- Next bounded task: resolve PR #6's stale/non-mergeable integration path through explicit review, preserving the frozen payload and current compiler blobs. After the baseline is integrated or equivalently included in a fresh isolated candidate branch, prepare the corrected 7B test/patch plan and require 83 + 23 + 32 = 138 same-commit Windows results. Keep ABI repair and autonomous agent implementation separately gated.


## PR mergeability re-check correction - 2026-11-22

A repeated live GitHub PR metadata read supersedes the initial mergeability values recorded in the audit above. At default HEAD `c7bd85a108d97800e7f03b338cf60089a18f4f4e`, GitHub reports PR #6, PR #5, PR #7, and PR #4 as `mergeable=true`; they are still OPEN and UNMERGED (PR #7 remains DRAFT). The initial read returned false, but two subsequent reads returned true. Use the repeated latest value; do not describe these PRs as conflict-blocked.

The compare endpoints still report divergence from default: PR #6 is 15 commits ahead / 21 behind, PR #5 is 2 ahead / 21 behind, and PR #7 is 9 ahead / 21 behind, all with merge base `352c65e05524d494970b2d8b52b7089d12d19435`. This is a staleness/integration review concern, not proof of merge conflicts. PR #6 must remain unmerged by this automation regardless of the GitHub mergeable flag. No PR state or source was changed.


## Final PR metadata consistency note - 2026-11-22

The GitHub connector returned alternating `mergeable` values for PRs #6, #5, and #7 across repeated live reads (false, true, false, then true). The field is therefore treated as UNSTABLE / UNKNOWN in this audit; neither value is used to claim a merge conflict or a clean merge. The stable facts are: all three PRs remain OPEN / UNMERGED (PR #7 is DRAFT), their head SHAs remain unchanged, and compare reports divergence from the default branch. At default HEAD `c7bd85a108d97800e7f03b338cf60089a18f4f4e`, PR #6 was 15 ahead / 21 behind, PR #5 2 ahead / 21 behind, and PR #7 9 ahead / 21 behind. The two later documentation-only commits increase the behind count by two; re-query compare before any future branch operation. PR #6 must not be merged by this automation regardless of metadata.


## Final default HEAD and PR divergence snapshot - 2026-11-22

At default HEAD `e965c0e0848855b48b1e7cfe27707e0d369eb56b`, the compare endpoint reported PR #6 15 ahead / 25 behind, PR #5 2 ahead / 25 behind, and PR #7 9 ahead / 25 behind; all are diverged from merge base `352c65e05524d494970b2d8b52b7089d12d19435`. The earlier note's two-commit increment described the state before the two final consistency-note commits; this snapshot supersedes it. The two status-only commits appended after this snapshot add two more commits to default, so expected behind counts become 27. Re-query before future branch operations. GitHub's mergeable field remains UNSTABLE / UNKNOWN due alternating reads. No PR is merged or modified.


## Live status update - 2026-11-22 - issue synchronization

- New baseline integration PR: [#11](https://github.com/Sharnou/Sharnou-Compiler/pull/11), branch `automation/m6-baseline-current-head-20261122`, commit `37451e384e2e7e669c8368882225619cc9a67e67`, based on current default `d79873e1941b22f1f9eb1413d58e874d77d54e17`. It adds five exact file blobs reused from PR #6; no compiler/test implementation files changed.
- PR #11 Windows run [45003405485](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45003405485) was in progress when recorded. Do not report new-head 83-case success until its log is inspected.
- Default branch Stage 7A Windows run [44996610001](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44996610001) passed 23/23 on exact HEAD `d79873e...` (8 positive, 12 negative, 3 instruction checks). This is WINDOWS CI PASS, not separate user-local evidence.
- PR #6 remains open/unmerged and untouched; its old head is 15 ahead / 27 behind current default. PR #11 is the fresh integration path. PR #5 remains an unaccepted Stage 7B proposal; PR #7 remains a draft test orchestrator, not an AI source generator.
- Issue #1 current-source ABI inspection remains static-only and confirms no stack probe, no unwind metadata, no runtime ABI sentinel tests, and no generic API marshaller. Self-hosting remains blocked.
- Daily `Sharnou DevAgent Progress` automation was re-enabled; weekly `Advance Sharnou Stack` remains enabled; old Honour War daily-upgrade automations remain disabled.
- No compiler, PE verifier, Stage 7A test or engine/game source was changed. No PR was merged; no local Windows build/test was executed by the assistant.


### Fresh PR #11 Windows baseline replay - 2026-11-22

- Run [45003405485](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45003405485), job `windows-m6-83` ID `137149638940`, completed with conclusion `success` on exact PR head `37451e384e2e7e669c8368882225619cc9a67e67`.
- Windows logs: Stage 2 25/25; Stage 4 20/20; PE verifier 4/4; Stage 5 25/25; Stage 6 9/9; aggregate 83/83. ASCII/no-BOM check PASS; no FAIL lines in log.
- Classification: **WINDOWS CI PASS ON PR #11**. The default branch still does not contain the baseline because PR #11 remains open/unmerged.
- PR #11 is two documentation-only commits behind the latest default head after session-state/register updates; no compiler/test sources were changed in those two commits.
- The separate R25-R4 archive comparison remains NOT RUN. Do not close issue #9 yet.


### PR #11 post-CI branch synchronization - 2026-11-22

- New PR head: `614a9badfd4aa2b9682bad384147c3b1e6066020`; base: `cbc8ea0e0bb65e1a4bf1de748fb9aad8d30433ae`; compare status ahead 2 / behind 0.
- Run 45003405485: Windows baseline 83/83, conclusion success, on predecessor tree commit 37451e3...
- Run 45003405576: Stage 7A 23/23, conclusion success, on the same predecessor tree commit.
- Branch sync was a non-force merge commit incorporating only two status-document commits from default. The five baseline file blobs and all compiler/verifier/test/fixture blobs are unchanged. No Windows run is claimed on merge commit 614a9...
- PR #11 remains open; do not close issue #9 until normal PR integration and the independent R25-R4 archive comparison are complete.


### Final PR #11 head and status snapshot - 2026-11-22

- Feature branch head: `939a8b63085e0ef8f2f23b01d5122d4c702e7625`; base at last compare: `b90710f05abb85563e6c87885dbd72caba61899d`; PR diff exactly five baseline paths.
- PR #11 Windows evidence: run 45003405485 baseline 83/83; run 45003405576 Stage 7A 23/23; both run on predecessor code/test tree `37451e384e2e7e669c8368882225619cc9a67e67`. Subsequent merge commits add only status docs from default, without changing compiler/verifier/test/fixture/payload blobs. Do not claim CI on `939a8b6...`.
- This status-only documentation commit advances default; PR #11 will be one docs-only commit behind afterward. No source conflict is introduced by the status docs.
- PR #11 remains open/unmerged. Baseline is not yet on default. Issue #9 remains open until normal integration and the separate R25-R4 archive comparison are complete.


### Final same-head Windows CI evidence - 2026-11-22

- PR #11 exact head `3e8dec1475d45ae2537fc30bd398ebe5a7ee7b67`.
- M6 frozen baseline run [45004007198](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45004007198): success, 83/83 (Stage 2 25, Stage 4 20, PE verifier 4, Stage 5 25, Stage 6 9); ASCII/no-BOM PASS.
- Stage 7A run [45004007206](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45004007206): success, 23/23 (8 positive, 12 negative, 3 instruction/branch checks); ASCII/no-BOM PASS.
- Both runs tested the same exact PR head. No FAIL result lines were present.
- PR #11 is OPEN / UNMERGED. It has only five intended baseline additions. The default branch still does not contain those files until normal PR integration.
- Issue #9 remains open until integration and R25-R4 archive comparison. Issue #10 has WINDOWS CI PASS but no separate user-local M7A confirmation. Issue #1 ABI gates remain unresolved and static-only.


### Latest exact-head Windows results - 2026-11-22

PR #11 head `d33778f6f23a006965f25aeb4dfc8e55cdc49d22` passed both workflows:
- [45004124843](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45004124843): frozen M1-M6 83/83, job success. Breakdown: Stage2 25, Stage4 20, PE verifier 4, Stage5 25, Stage6 9. ASCII/no-BOM PASS.
- [45004124879](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45004124879): Stage 7A 23/23, job success (8 positive, 12 negative, 3 instruction/branch checks). ASCII/no-BOM PASS.
- Both run against the same exact PR head; no FAIL test records.
- PR remains OPEN / UNMERGED; only five baseline additions are in its diff. The default branch still lacks the baseline. R25-R4 archive comparison NOT RUN.
- After this status-only docs commit, PR #11 will be one documentation-only commit behind default. Source/test content is unchanged.


### Synchronized PR head c525a44 - final Windows workflow evidence

- [Run 45004279512](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45004279512): M1-M6 baseline **83/83 PASS**, exact PR head `c525a4491f033dc882488ab84fbb312c5e477061`.
- [Run 45004279593](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45004279593): Stage 7A **23/23 PASS**, same exact PR head.
- Both Windows jobs concluded success and passed ASCII/no-BOM checks. No failed test records.
- PR #11 has exactly five intended baseline paths in its diff and was 6 ahead / 0 behind before this status-only default-branch documentation commit. Default branch still lacks baseline until normal PR integration. No PR merge occurred.


## Live 7A / frozen-baseline audit and 7B proposal - 2026-11-22

### Current default branch and Windows results
- Repository `Sharnou/Sharnou-Compiler`, branch `Sharnou-Compiler`, HEAD `45c83e1941fd74ca1ce94a4f0bc9ffe72a43efe3`.
- Default Windows run [45004368571](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45004368571), job `137152555458`, succeeded on this exact HEAD: Stage 7A 23/23 (8 positive, 12 negative, 3 instruction/branch checks); ASCII/no-BOM PASS.
- PR #11 current head `135b7eec7bf13fc147756dfaeeb3f92eab57a250`, OPEN / UNMERGED, is 7 ahead / 0 behind and adds only the five frozen-baseline files. Windows run [45004395351](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45004395351), job `137152637466`, succeeded with Stage 2 25/25, Stage 4 20/20, PE verifier 4/4, Stage 5 25/25, Stage 6 9/9: **83/83**. Same-head Windows run [45004395353](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45004395353), job `137152637335`, succeeded with Stage 7A **23/23**. Both runs tested exact PR #11 head `135b7eec7bf13fc147756dfaeeb3f92eab57a250`, which has the current default compiler and Stage 7A source/test blobs.
- The 83-case M6 suite remains absent from default until normal PR #11 integration. Case-intent classification from the prior audit is 36 positive / 47 negative; this split is not a field in the manifest, which records the exact suite totals.
- Issue #9 remains OPEN: review/integration of PR #11 and the file-by-file R25-R4 archive comparison remain outstanding. Do not merge PR #11 automatically.

### PR inventory and 7B candidate
- PR #6 remains OPEN / UNMERGED, head `9dfe1bc09685a6f7deb9d29b5192b1aae0686039`, now 15 ahead / 37 behind current default.
- PR #5 remains OPEN / UNMERGED, head `0b8dee87b699eabcaaac37f111686231fb29a82c`, 2 ahead / 37 behind; it is an old, unaccepted 7B proposal.
- PR #7 remains OPEN / DRAFT and is a native test orchestrator proposal, not an AI source-writing agent. PR #4 remains open/unmerged. No PR was changed or merged.
- PR #5 workflow [44693097619](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44693097619) succeeded on its older source tree: Stage 7A 23/23 and proposed Stage 7B 32/32 (15 positive, 13 negative, 4 instruction-presence checks). It did not run the 83-case baseline and does not establish current-default acceptance.
- Static review identifies test gaps in that candidate: all short-circuit side-effect cases use constant left operands; no dedicated Boolean function argument/return ABI rejection tests; branch checks search opcode byte patterns but do not decode/validate rel32 targets. The existing nested-loop case tests innermost break/continue, but deeper nested break/continue coverage should be added. The earlier alleged dynamic-left short-circuit bug was not reproduced; compile-time constant validation is not itself runtime evaluation.
- Proposed 7B only (not accepted or implemented): Boolean values and strict typing; !, &&, || with precedence and short-circuit runtime branches; break/continue with innermost-loop target stack; nested returns with conservative return-path analysis. Keep the M7A integer condition behavior compatible, do not coerce integer to Boolean in logical expressions, and reject Boolean function arguments/returns while the function ABI remains integer-only.
- New tests should cover dynamic-variable-left short-circuit skip and evaluate paths, nested loops/conditionals, Boolean typing/negative cases, return-path cases, and a rel32 target decoder. Require M6 83 + M7A 23 + the full 7B suite on one exact commit before acceptance.

### Remaining blockers
- Issue #10 remains OPEN: Windows CI now verifies Stage 7A, but user-local Stage 7A acceptance has not been separately reported.
- Issue #1 ABI risks remain OPEN / static-only: no large-frame stack probe; no PE unwind metadata (.pdata/.xdata); no runtime nonvolatile-register/RSP/stack-argument sentinels; no generic checked API-call marshaller.
- Native self-hosted `SharnouCompiler.exe` is NOT BUILT / NOT RUN. PR #7 DevAgent is only a test orchestrator; autonomous source generation, durable worker/checkpoint/recovery, deployment, and restart/runtime proof are NOT IMPLEMENTED / NOT RUN.
- Current source changes this session: none. Only repository status documentation was updated; no workflows were dispatched.


## Live audit - 2026-11-23

- Default branch HEAD: `12a7daade17ee01519566eea5bc668ecab4a537e`. Latest default Windows run [45006046266](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45006046266) passed Stage 7A 23/23 (8 positive, 12 negative, 3 instruction/branch checks).
- PR #6 remains OPEN / UNMERGED at `9dfe1bc09685a6f7deb9d29b5192b1aae0686039`, 15 ahead / 39 behind. Its same-head Windows runs 44700641397 (83/83, attempt 2) and 44700641419 (7A 23/23, attempt 2) succeeded. Do not merge it.
- PR #11 remains OPEN / UNMERGED at `135b7eec7bf13fc147756dfaeeb3f92eab57a250`, 7 ahead / 2 behind current default. The two commits behind are docs-only; the five-file baseline diff is unchanged. Same-head runs 45004395351 (83/83) and 45004395353 (7A 23/23) succeeded.
- The 83-case totals are Stage 2 25, Stage 4 20, PE verifier 4, Stage 5 25, Stage 6 9; case-intent split 36 positive / 47 negative. The baseline remains PR-only, not part of default.
- Compiler SHA-256 reported by Windows CI: `f1cb1ea2920c62c781f317b52ba281c2a7df72f626638a4aab71ff8d2dd47ead`; PE verifier SHA-256: `8efec55da3a1614f30272227f8d8158710337cb06148fb7f98b8fa2ff013a3de`. Current default and PR #11 compiler/verifier/test/workflow blobs match.
- Baseline provenance gate remains open: the runner checks the compressed bundle and embedded member hashes but does not read the original `SHA256SUMS.txt`; the separate R25-R4 archive comparison is NOT RUN.
- PR #5 remains an unaccepted 7B proposal; run 44693097619 passed 7A 23/23 and 7B 32/32 on its old head, without the 83-case suite. Add dynamic-variable-left short-circuit tests, Boolean function ABI rejection tests, deeper nested-loop tests and rel32 target decoding before any acceptance.
- PR #7 remains a DRAFT native test orchestrator. Run 44758761226 built `SharnouDevAgent.exe` (SHA-256 `9F128ED96972858B13C763B4324813B3D6A1970737F2403C10C70717CE947341`), executed it with exit code 0 and uploaded artifact 14654214120. It does not generate source or connect to an AI service. Its process API has no allowlist, sandbox, timeout, process-tree containment or cancellation; this is a design gate before model-controlled execution.
- Issue #1 ABI risks remain open. Native `SharnouCompiler.exe`, durable autonomous worker/checkpoint/recovery, model/API connectivity, source generation, host deployment and restart proof remain NOT BUILT / NOT IMPLEMENTED / NOT RUN.
- No source changes and no workflow dispatch. 7B remains unaccepted; do not update the accepted development plan. Next: normal review of PR #11, R25-R4 archive comparison, ABI gate, then a fresh isolated 7B branch with 83 + 23 + 7B validation on one exact commit.


## Issue #14 - Autonomous SharnouDevAgent architecture and implementation

- Tracking issue: https://github.com/Sharnou/Sharnou-Compiler/issues/14
- Architecture: `Docs/SHARNOU-DEVAGENT-AUTONOMOUS-ARCHITECTURE.md`.
- User request: advance the native test orchestrator into a local-first autonomous software-development agent with web/local search, read/download/learn, planning/reasoning, specialist agent creation/editing, bug repair and test-backed auto-correction, authorized reverse engineering, and optional OpenAI/Perplexity second opinions.
- Current default branch has no DevAgent process intrinsic. Open draft PR #7 is only a test orchestrator. Its `CreateProcessA` wrapper accepts raw command text and waits indefinitely; no allowlist, timeout/cancellation, Job Object containment, or durable recovery exists. It is not suitable for model-controlled execution.
- Required first gates: resolve the frozen 83-case baseline integration and ABI issue #1; design a typed process broker with allowlisted executables/argument arrays, workspace boundaries, timeout/cancellation, process-tree containment, bounded output, and security tests; then add native WinHTTP/research/download quarantine, content-addressed knowledge store, one in-process local inference runtime, task planning/evidence memory, declarative agent profiles, bounded patch/rollback, and authorized static PE/x64 analysis.
- OpenAI Responses and Perplexity Agent API are optional provider adapters, not local dependencies. API secrets must use Windows Credential Manager/DPAPI, must never enter source/prompts/logs, and private source must not be transmitted without explicit approval.
- Do not grant broad system-level control, privilege escalation, automatic execution of downloaded binaries, arbitrary shell access, or auto-merge/release. Agent manifests cannot grant themselves new permissions.
- Status: ARCHITECTURE RECORDED; SOURCE IMPLEMENTATION NOT STARTED; LOCAL MODEL NOT BUILT; AUTONOMOUS SOURCE REPAIR NOT RUN.


## Live compiler/baseline audit correction - 2026-11-24

This entry supersedes earlier PR #11 ahead/behind counts in the historical entries above; prior records are retained for audit history.

- Current default HEAD at review: `ff24777d241332ffc5a6a43d16cc688ff9f4dff7`. The session-state-only status commit for this run is `1d55cd00d93e60d0c57bf5be180b7afe229d2a3d`.
- PR #11 remains OPEN / UNMERGED at `135b7eec7bf13fc147756dfaeeb3f92eab57a250`, 7 ahead / 9 behind. The nine commits behind are all documentation-only (AI plan, issue register, session state, DevAgent architecture document, README); the five-file baseline diff is unchanged. Its same-head Windows runs 45004395351 (83/83) and 45004395353 (Stage 7A 23/23) both succeeded. Current default and PR #11 compiler/verifier/Test.ps1/Stage 7A test/workflow blobs are identical. Do not merge automatically.
- PR #6 remains OPEN / UNMERGED at `9dfe1bc09685a6f7deb9d29b5192b1aae0686039`, 15 ahead / 46 behind. Its same-head Windows runs 44700641397 (83/83) and 44700641419 (Stage 7A 23/23) succeeded on attempt 2. The five baseline file blobs are identical to PR #11. Do not merge PR #6 by automation.
- The current default Stage 7A workflow run 45291564684 on `ff24777d241332ffc5a6a43d16cc688ff9f4dff7` succeeded: 23/23 (8 positive, 12 negative, 3 instruction/branch checks).
- Baseline provenance remains a blocker: the runner checks the pinned compressed payload and embedded member hashes but does not read the original `SHA256SUMS.txt`, while the manifest says member hashes were checked against that original manifest. The separate R25-R4 archive comparison remains NOT RUN. Preserve the original archive SHA-256 `0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164`, payload SHA-256 `3dd1d7417874159c0bc625edbbc1e8cee1ae7d8a6ea42f30b4dd80ba92102748`, and R25-R4 SHA-256 `CA01AEACB2E35C6E8039E58F15202A01399DAEA3E0A24E7B4D357772C8EF1274`.
- PR #5 remains OPEN / UNMERGED and unaccepted at `0b8dee87b699eabcaaac37f111686231fb29a82c`, 2 ahead / 46 behind. Run 44693097619 passed 7A 23/23 and proposed 7B 32/32, but did not run the 83-case baseline. Its test gaps remain dynamic-variable-left short-circuit paths, explicit Boolean function argument/return rejection, deeper nested-loop coverage, and rel32 target verification. The `Get-ConstantValue` traversal of a dynamic-left RHS is compile-time constant-arithmetic validation, not a demonstrated runtime short-circuit defect.
- Issue #1 ABI gates remain open: stack probing, unwind metadata, nonvolatile-register/RSP/argument runtime probes, and generic checked Windows API marshalling. Issue #9 remains OPEN until baseline integration and the R25-R4 comparison are complete. Issue #10 remains OPEN because user-local Stage 7A acceptance has not been separately reported.
- PR #7 remains a draft native regression orchestrator, not an AI source-generating agent. Run 44758761226 passed the native test utility with process exit code 0; the process interface still lacks a reviewed allowlist, structured arguments, sandbox/workspace boundary, timeout/cancellation, Job Object containment, and output bound.
- No compiler/source/test/workflow implementation changed. The next dependency remains human review of PR #11, independent baseline provenance comparison, and ABI gate planning before any isolated 7B implementation.


## Live SharnouDevAgent audit - 2026-11-25

### Default-branch and PR inventory

- Default branch starting HEAD: `2dfceaa72b609fd3b8f839605ee5582e7b686151`.
- The default branch contains no DevAgent implementation source, no DevAgent example/test runner, and no process-launch intrinsic. Issue #14 remains the tracking request; issue #12 remains a proposed read-only Windows Binary Reverse Engineer capability.
- PR #7 is the only native DevAgent prototype reviewed. It is OPEN / DRAFT / not mergeable, head `ac3849800412b1208acb540ef090ffb3ac0455ca`, 9 ahead / 50 behind default, and changes 9 files. It is stale and must not be merged or used as the current source base.
- PR #13 is documentation-only and does not implement the reverse-engineering capability.

### PR #7 source and execution audit

- The PR #7 intrinsic `sh_dev_run_process(String)` forwards arbitrary command-line text to `CreateProcessA`, inherits standard handles, and waits with `WaitForSingleObject(INFINITE)`.
- Missing mandatory process controls: registered executable/hash allowlist, structured argument arrays/schema, canonical workspace-root confinement, environment allowlist, output cap, timeout/cancellation, Job Object process-tree containment, and a reviewed restricted execution boundary. This process interface is UNSAFE FOR MODEL-CONTROLLED INPUT and must not be exposed to model output.
- Historical Windows run [44758761226](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44758761226) succeeded only as a fixed native regression orchestrator: it propagated child exit code 7, ran Stage 7A 23/23, exited 0, and uploaded artifact `14654214120`. The log explicitly prints `Self-hosted native SharnouCompiler.exe: NOT YET IMPLEMENTED` before `SharnouDevAgent result: PASS`. That PASS is not AI inference, source generation, autonomous repair, restart recovery, or a self-hosted compiler result.
- The old PR #7 workflow was not rerun in this audit because its process runner still launches arbitrary command strings without the required controls.

### Issue #12 and #14 disposition

- Issue #12's PE/COFF parser, DLL/export catalogue, DXBC/HLSL analysis, and safe System32 capability probes are proposals only; no corresponding default-branch implementation or tests were found.
- Issue #14's local inference runtime, task planner, durable evidence/restart journal, typed tool registry, declarative agent profiles, bounded patch/rollback engine, and autonomous repair loop are NOT IMPLEMENTED / NOT RUN.
- Do not claim SharnouDevAgent is an autonomous AI development agent. The repository currently has a documented architecture plus a stale native test-orchestrator proposal.

### Blocking prerequisites and next gate

- Issue #9 remains open: the frozen 83-case M1-M6 baseline is still outside default in PR #11; human review/integration and original-manifest/R25-R4 provenance reconciliation remain outstanding.
- Issue #1 remains open: large-frame stack probing, Windows x64 unwind metadata (`.pdata`/`.xdata`), runtime nonvolatile-register/RSP/stack-argument probes, and generic checked API-call marshalling remain unresolved.
- The DevAgent architecture makes the baseline and ABI gates prerequisites to model-controlled compiler/process execution. Do not bypass them with PR #7.
- Next implementation must start from a fresh feature branch after those prerequisites, beginning with the typed allowlisted process broker and adversarial security/rollback tests. Research/download quarantine, PE/x64 analysis, local inference, planner/subagents, autonomous repair, and optional providers follow in the documented dependency order.

Classification: REPOSITORY PRESENT / STATIC REVIEWED; historical PR #7 WINDOWS CI PASS for the test-orchestrator demo only; current-default DevAgent NOT PRESENT; autonomous AI NOT IMPLEMENTED / NOT RUN; safe implementation BLOCKED by issues #9 and #1.


## Scheduled live compiler and DevAgent audit - 2026-11-26

- Default branch HEAD `f80dae6fc6efccce84bc733a7529664085b3250e`; default Stage 7A run [45638680338](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45638680338) passed 23/23 at `6899a086bb9b212a7a1e714d1e8fba375ae28fb6`. The three intervening commits changed only the session-state document.
- PR #6 remains open/unmerged at `9dfe1bc09685a6f7deb9d29b5192b1aae0686039`; 15 ahead / 55 behind. Runs 44700641397 (83/83) and 44700641419 (23/23) remain its latest successful Windows evidence.
- PR #18 remains open/draft at `3cefcd4dc9ecdd68dee137749a1dbd27f145e88c`; 149 ahead / 0 behind, 32 changed paths. Exact-head Windows runs 45772673929 (combined) and 45772673986 (baseline) succeeded; push equivalents 45772670498 and 45772670450 also succeeded.
- Combined exact-head results: Stage 7A 24/24 (9 positive, 12 negative, 3 instruction checks); collection imports 2/2; stack-probe/unwind 6/6; Runtime ABI PASS; 14 named broker assertions PASS; M1-M6 83/83; Combined result PASS. Compiler SHA-256 `855d4e67b47030557efd7a58945c102eb8b2419cb866ae31e487e74ffe304141`; verifier SHA-256 `db360b5ca511119cce5362aa6ce2e74fc4b4d81bcdfbbf668930eb1f9da691df`.
- Earlier run 45771836551 failed only at the broker fixture output comparison on prior head `4f03b25841dd3e35e48abb6713024a075fdcd08b`; the later single-separator image-suffix correction at `7a15892a...` is followed by successful exact-head runs.
- The PR18 security design document was updated in the latest docs-only commits to match native CNG and image-derived workspace discovery. The broker still changes process-wide current directory and does not restore it; this needs explicit serialization or removal before concurrent use.
- The default branch has no source changes from this audit. Only the session-state and issue-register status documents are changed; no compiler, test, workflow, runtime, Engine, IDE, or game source is changed. The development plan remains unchanged because 7B and autonomous-agent scope are not newly accepted.


## Scheduled live blocker and DevAgent update - 2026-11-27 08:08 Africa/Cairo

### Baseline and ABI
- Default HEAD at review: 8893ef5156b271132a4104300beb55cac5a74923. Latest default Stage 7A run 45638680338 passed 23/23 on 6899a086bb9b212a7a1e714d1e8fba375ae28fb6; the five commits to current HEAD changed only the session-state and issue-register documents.
- PR #6 remains OPEN / UNMERGED at 9dfe1bc09685a6f7deb9d29b5192b1aae0686039, 15 ahead / 57 behind. Its latest runs 44700641397 (83/83) and 44700641419 (Stage 7A 23/23) succeeded. Do not merge it automatically.
- PR #18 carries the baseline and ABI candidate but remains OPEN / DRAFT / UNMERGED at a8e0ebcf3bfa453cf0011fee673522743e9d300e, 197 ahead / 2 behind, 48 changed paths, 7,846 additions / 117 deletions; mergeable=false. Its exact-head run 45918027479 passed the baseline 83/83. The baseline remains absent from default.
- The baseline runner records members_verified_against_original_sha256_manifest=false; it does not independently load the original SHA256SUMS.txt. The separate R25-R4 archive comparison remains NOT RUN. Keep issue #9 OPEN.
- PR #18 Windows run 45918027351 passed Stage 7A 24/24 (9 positive, 12 negative, 3 instruction checks), collection imports 2/2, stack-probe/unwind 6/6, Runtime ABI, DevAgent broker phase-1, M1-M6 83/83 and Combined result. These are feature-branch results, not default-branch acceptance.
- Issue #1 remains OPEN. The candidate's stack-probe/unwind suite passed 6/6 and Runtime ABI passed, but no OS RtlVirtualUnwind/exception-dispatch runtime test was found. Emit-Win64CallIat supports typed stack descriptors up to 12 arguments; the first four register arguments remain manually prepared, so a complete signature-driven API marshaller is still missing.

### DevAgent security boundary
- PR #18 Phase 2B.2-2B.4 remain test-only PowerShell/.NET P/Invoke fixtures, not production broker integration. Latest runs: 45918027341 (integrated fixture SUCCESS; 11 profile/token, 30 ACL and 41 Job Object assertions), 45918027348 (ACL 30/30), 45918027377 (Job Object/AppContainer 41/41), and 45918027504 (workspace transaction/security 46/46). ABI contract run 45918027532 succeeded.
- The Phase 2B.4 fixture verifies a real AppContainer token, exact package SID, Low-or-lower integrity, zero capabilities, Job Object membership and fail-closed resume ordering for fixed System32 whoami.exe. It does not accept model/user-selected commands, paths or arguments.
- Explicit custom CreateProcessW environment creation failed with Win32 203 on prior head a2e3aae9... (runs 45917660587 and 45917660542). Current successful fixture uses lpEnvironment=NULL and inherits the runner environment for the fixed whoami test. The clean production environment remains BLOCKED.
- The production Phase-1 broker still uses CreateProcessA with the caller token and inherited environment, no AppContainer integration, and no stdout/stderr handle capture. It also changes process-wide current directory without restoring it. Do not expose it to model-generated plans.
- Next bounded proposal: Phase 2B.5 test-only STARTUPINFOEX handle allowlist and bounded concurrent stdout/stderr capture. Use the exact child write-handle list, non-inheritable parent read handles, STARTF_USESTDHANDLES, concurrent stream drains, a combined byte cap and Job Object termination on overflow. The handle-list attribute requires bInheritHandles=TRUE. Keep clean-environment remediation as a separate production gate. No source implementation or workflow dispatch was authorized in this run.

### Disposition
- Issue #9: OPEN; baseline integration and provenance remain pending.
- Issue #1: OPEN; partial ABI CI evidence on PR #18, full generic marshalling/OS unwind acceptance pending.
- Issue #14: OPEN; Phase 2B.4 test-only fixture passes; clean environment and Phase 2B.5 output isolation remain pending.
- Milestone 7B remains unaccepted; PR #5 is still proposal-only.
- No compiler/test/build/runtime/Engine/IDE/game source changed; no PR or workflow was modified. Keep the accepted development plan unchanged.


## Stage 7B candidate re-audit - 2026-11-27 08:08 Africa/Cairo

PR #5 remains OPEN / UNMERGED at 0b8dee87b699eabcaaac37f111686231fb29a82c, 2 ahead / 59 behind current default, with three changed paths (compiler, root test runner, Stage 7B test). Exact-head Windows run [44693097619](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44693097619) passed Stage 7A 23/23 and Stage 7B 32/32 (15 positive, 13 negative, 4 instruction checks), but did not run the 83-case baseline. Do not merge or copy this stale candidate automatically.

Static review found a short-circuit constant-evaluation gap: when the left operand of a logical node is dynamic, Get-ConstantValue still traverses the right subtree. This is compile-time constant-arithmetic validation, not runtime RHS execution, but it can reject an expression whose RHS should be skipped at runtime (for example a dynamic Boolean left operand and a constant divide-by-zero RHS). The positive tests only use literal left operands for the short-circuit skip/evaluate cases. The four machine-code checks test opcode presence and do not decode rel32 destinations.

Proposal-only test expansion: four dynamic-variable-left AND/OR skip/evaluate cases; two explicit Boolean function argument/return ABI rejection cases while function ABI remains integer-only; one three-level nested-loop target case; and rel32 destination decoding for the four existing machine checks. This yields a 39-case Stage 7B suite (20 positive, 15 negative, 4 instruction checks) and a 145-case same-commit gate (83 baseline + 23 Stage 7A + 39 Stage 7B). Preserve the original 83 cases unchanged. Milestone 7B remains unaccepted and unimplemented; use a fresh isolated branch only after explicit scope approval and baseline/provenance prerequisites.

## Scheduled audit - 2026-11-27

### User-approved scope change

The user explicitly approved the required implementation scope for compiler milestones 7B-7E and Engine/Honour War milestones 8-13, plus the autonomous Sharnou AI development agent and advanced Internet/OpenAI/Perplexity bug-research escalation. This supersedes earlier historical entries that described 7B as unaccepted scope. It is scope approval only: no existing PR is approved for merge and no implementation is accepted by this scope statement. The master plan records the exact acceptance criteria in section 12.

### Current compiler and DevAgent candidate state

- Default branch before this run's status writes: HEAD d71855e... (re-fetched at run start). A status-only plan commit was created: 0d72e58940d2fe295da4539eea2cf4f98a77ec48. The default Stage 7A Windows workflow [45963690266](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45963690266) passed 23/23 on that exact documentation-only commit.
- PR #24 remains OPEN / DRAFT / UNMERGED, branch devagent-acl-transaction-recovery-20261126, latest head 21d00a80f51f3df7ebde4a16c18702d601402a25, base 8893ef5156b271132a4104300beb55cac5a74923, GitHub mergeable=false. Do not merge or rebase automatically.
- PR #24 changes this run: Stage0/SharnouCompiler.ps1 (journal validation diagnostics and metadata-only path probe) and Tests/Test-DevAgentBroker.ps1 (unsigned diagnostic constant conversion and expected first-signature rejection code). These are isolated branch changes; no compiler source was written to default.
- M1-M6 baseline workflow [45963617323](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45963617323) passed 83/83 on candidate head 21d00a80f51f3df7ebde4a16c18702d601402a25: Stage 2 25/25, Stage 4 20/20, PE verifier 4/4, Stage 5 25/25, Stage 6 9/9.
- Candidate Stage 7A workflow [45963617259](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45963617259) was IN_PROGRESS at the latest check. Do not infer a conclusion from an unfinished job.
- Prior exact-head run [45963052813](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45963052813) failed crash recovery with status -2405. The test's PowerShell CreateFile probes and direct journal read succeeded; journal magic/version and descriptor lengths were valid. The native GetFileAttributesA call on the broker-constructed journal path returned Win32 ERROR_ACCESS_DENIED (5). Workspace root, Build and broker directory SDDL remained transient after failure, so rollback was not proven.
- Earlier diagnostic-only candidate runs: [45961851035](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45961851035) failed because PowerShell could not convert the signed 0x80000000 literal to UInt32; [45962179131](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45962179131) exposed a more precise first-signature status (-450), requiring the corresponding malformed-input expectation to be updated. These were test/diagnostic failures, not successful crash-recovery evidence.
- The latest commit adds a native metadata-only CreateFile probe after the generic-read open fails. Run 45963617259 is expected to reveal whether the native process can open the same path with zero desired access. Its result is pending. No root cause is claimed yet.

### Security and autonomous-agent disposition

- PR #18 Phase 2B.4 remains a test-only AppContainer/Job Object fixture, not production broker integration. The explicit custom environment block failure (Win32 203) remains an independent production blocker.
- PR #24 crash-safe ACL recovery is not accepted until the exact DACL/mandatory-label rollback is demonstrated after forced parent death and the journal is safely retired.
- Bounded concurrent output/handle isolation and clean environment are still required before model-facing process execution. Model-generated process execution remains DISABLED.
- PR #7 is a historical native test orchestrator, not an autonomous AI source-generating agent. No persistent SharnouDevAgent, provider adapter, durable autonomous worker, self-hosted compiler, or deployment proof exists.
- OpenAI and Perplexity API credentials and a persistent Windows host remain external prerequisites for live provider/worker deployment. Credential-free mocks and local/offline work must remain possible.

### Next dependency-ordered work

1. Inspect the final Windows log for run 45963617259 and decode the metadata-only probe result.
2. Fix the actual native journal path/open defect; do not weaken ACL policy to make the test pass.
3. Re-run crash recovery, malformed-journal, Job Object termination, exact rollback, journal-retirement and reparse-point adversarial tests on the same candidate head.
4. Reconcile the candidate with current default through a new isolated branch if necessary; PR #24 is stale and must remain draft/unmerged.
5. Return to the accepted compiler dependency sequence: frozen baseline provenance and ABI acceptance, 7B-7E implementation and tests, native runtime/security prerequisites, then the Sharnou-compiled autonomous agent. Engine 8-13 follow the approved dependency order.

### Follow-up diagnostic commit - 2026-11-27

PR #24 candidate head advanced to bd411c2fc777006f9b1160ab8d3d5992c2a15afa. Stage0/SharnouCompiler.ps1 now emits the exact native journal path to redirected stdout on the read-open failure path, using already-imported GetStdHandle and WriteFile APIs; no new import was added. The metadata-only CreateFile probe remains immediately after this path echo. This is temporary diagnostic code, not production behavior.

- M1-M6 run [45964360562](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45964360562): WINDOWS CI PASS 83/83 on exact head bd411c2fc777006f9b1160ab8d3d5992c2a15afa.
- Stage 7A/broker run [45964360481](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45964360481): IN PROGRESS at the latest check; no conclusion claimed.
- Required next evidence: inspect the final log for ACL_RECOVERY_NATIVE_PATH, compare it byte-for-byte with the PowerShell-computed journal path, then decide whether the defect is path construction or process token/ACL access. Do not weaken ACLs to force a pass.


## Phase 2B.8 R5.1.a/b exact-head qualification update - 2026-11-28

- PR #33 R5.1.a remains OPEN / DRAFT at `2583faec76d5e469962756d17d2ffabecd6fcd98`. Windows Server 2025 run [46066382172](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46066382172) completed SUCCESS: PE relocation suite 21/21; Stage 7A 24/24; frozen M1-M6 baseline 83/83; combined PASS. Artifact 15231785189, SHA-256 `698ebd55dfb66b529cd8b001aa986e4832e995e8f37a68f7906c7db19546b725`.
- PR #35 R5.1.b remains OPEN / DRAFT at `ab00219f1aa9783c148035b754eebce7269f6fbb`, stacked on PR #33. Windows Server 2025 run [46070065850](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46070065850) completed SUCCESS: focused typed callback-pointer/Win64 ABI probe PASS; Stage 7A 24/24; frozen M1-M6 83/83; combined result and exact-head manifest PASS. Artifact 15232513039, SHA-256 `b246b9e588d06c956ce59ea6583b7da99f1d9a02f3e35df50e8a5fc9a99ed10f`. The callback test does not emit a numeric test total.
- PR #35 manifest explicitly sets `native_scm_service_implemented=false`. The test-only callback intrinsic is opt-in and absent from the default compiler catalog; these runs do not establish an SCM executable or service lifecycle.
- PR #36 remains OPEN / DRAFT and design-only for R5.2/R5.3. R5.1.c real Sharnou-generated SCM host and R5.1.d actual SCM lifecycle/failure/cleanup qualification remain mandatory prerequisites. Do not implement R5.2 service identity/key or R5.3 pipe transport before both R5.1.c and R5.1.d pass.
- The Low-IL AppContainer DPAPI protection subtest remains INCONCLUSIVE because the Windows PowerShell runner could not load `System.Security` (FileNotFoundException). It is not a pass and remains open.
- **Next bounded task:** R5.1.c inert Sharnou-generated service image, actual PE import/relocation/exception verification, and disposable Windows SCM lifecycle smoke tests. Keep model-facing/autonomous execution disabled; Phase 2B.8 remains NOT SECURITY ACCEPTED.

## 2026-11-29 - H.4.0-B Windows evidence and M1-M6 provenance correction

- H.4.0-B PR #60 remains OPEN / DRAFT / UNMERGED at 50f2503a6fb0c368b60b6c76ae99808cf16f129f, stacked on H.4.0-A PR #59 at feec3c852de9127257008ffdda7ef9d5e0d0bfc1. Exact-head push run 46233908168 and PR run 46233928116 both SUCCESS.
- H.1 19/19, H.2 28/28, H.3 21/21 and inherited DGA-GFX 198/198 passed (266/266). New stack-probe/unwind suite passed 6/6. Runtime ABI script passed seven named runtime checks plus fifteen named instruction-byte checks; it emitted no formal aggregate total. Native test PE hashes: 31BC6BB69C8AA34727DEE49B55F63226DDC9D1E2D00F19AC1368AC528DC396B2 and 093E0B2FA957641CE97C42356FE37D54793575E136F92A2EA4BC4DF853E12E6E.
- H.4.0-B is a Windows-CI-qualified source-transplant candidate, not ABI acceptance. No RtlLookupFunctionEntry/RtlVirtualUnwind test exists; imported calls still manually set RCX/RDX/R8/R9 or call Emit-CallIat directly; the PR workflow does not run Stage 7A or the 83-case baseline on the same head. Keep issues #1 and #58 OPEN. Next ABI tasks are H.4.0-C signature-driven call lowering, H.4.0-D OS unwind, H.4.0-E provenance, and H.4.0-F same-head combined qualification.
- PR #6's manifest claims members_verified_against_original_sha256_manifest=true, but its runner only checks the compressed payload digest and per-member hashes embedded in that payload. It never opens SHA256SUMS.txt or compares members with the original manifest. The original archive/manifest are not among PR #6 changed paths. Treat this flag as unsupported and keep issue #9 OPEN until independent original-manifest/archive provenance is demonstrated. PR #6's 83/83 remains payload execution evidence, not original-provenance acceptance.
- PR #5 remains OPEN / UNMERGED and its 32-case suite lacks dynamic-left logical tests, Boolean function argument/return negative cases, a three-level nested-loop case and branch-target decoding. The reviewed Get-ConstantValue behavior for unknown left operands is conservative, not a proven short-circuit defect; skipping the RHS could hide errors on a reachable path. Proposed 7B expansion remains 39 cases (20 positive, 15 negative, 4 instruction checks), with the combined 83+23+39=145 gate. No compiler source changes were made.
- No SharnouDevAgent.exe, local native inference, persistent AI worker/checkpoint/recovery or restart/deployment proof exists. Model readiness remains BLOCKED and model-facing process execution remains DISABLED.


## 2026-12-02 - Live compiler, baseline, ABI and DevAgent evidence

### Repository and branch state
- Default branch: `Sharnou-Compiler`, HEAD `4b0a4c235622cde49216309138b97360b7d056f8`. Compared with the last code-tested default commit `66f44eaa354df93e373b02d81ccced002b3ec56a`, four commits changed only `Docs/AI-ISSUE-REGISTER.md` and `Docs/AI-SESSION-STATE.md`; no compiler source, test, fixture or build path changed.
- Current default source blobs: compiler `ee01ef77b068df5d149934fbf463c43b34c54bf3` (Windows-run SHA-256 `f1cb1ea2920c62c781f317b52ba281c2a7df72f626638a4aab71ff8d2dd47ead`); PE verifier `3606b57920043882a2277ad41fd0e0578156944a` (Windows-run SHA-256 `8efec55da3a1614f30272227f8d8158710337cb06148fb7f98b8fa2ff013a3de`); Stage 7A test `80d8df1c9a6da7c8fb6f2b414c2929f07ba44804`; Stage 7A workflow `2b982f0165495854b52d346637e457932a5b0271`.

### B1 / Issue #9 - original M1-M6 archive and frozen baseline
- PR #6 remains OPEN / UNMERGED at `9dfe1bc09685a6f7deb9d29b5192b1aae0686039`, DIVERGED 15 ahead / 77 behind current default. Its 83-case run `44700641397` and same-head Stage 7A run `44700641419` both concluded SUCCESS. The 83-case run recorded Stage 2 25/25, Stage 4 20/20, PE verifier 4/4, Stage 5 25/25, Stage 6 9/9; compiler SHA-256 `f1cb1ea2920c62c781f317b52ba281c2a7df72f626638a4aab71ff8d2dd47ead`; verifier SHA-256 `8efec55da3a1614f30272227f8d8158710337cb06148fb7f98b8fa2ff013a3de`.
- PR #6's current compiler, verifier, Stage 7A test and Stage 7A workflow blobs are byte-identical to default. Its baseline manifest and `StdLib/Graphics.sharnou` are absent from default. The PR #6 runner still does not read/compare the original `SHA256SUMS.txt`, despite the manifest's unsupported `members_verified_against_original_sha256_manifest: true` claim; it validates the compressed payload and member hashes embedded in that payload. Its Stage 2 `if` case is temporarily compatibility-adapted. Thus PR #6's 83/83 remains useful payload-execution evidence, not original-toolchain replay or default integration.
- New Windows evidence on the separate open/draft PR #122 head `63e56aafc433e291a5432798a722f9e9263a0a1c`: run `46655599487` SUCCESS. H.4.0-E.2 verified the original M1-M6 archive (95,939 bytes, 126/126 files), original sidecar (125/125 hashes), and R25-R4 archive (611/611); Windows comparison is DIFFERENT: 126 common paths, 111 identical, 15 changed, 0 M1-M6-only, 485 R25-R4-only.
- On that same candidate run, the exact original archived toolchain replay intentionally reproduced the historical failure: 79 executed, 36 passed, 43 failed, 0 skipped; original M6 import-table gate remains FAILED_PRESERVED. The separate E.3.2 Fix1 candidate replay passed 83/83 (Stage 2 25/25, Stage 4 20/20, PE verifier 4/4, Stage 5 25/25, Stage 6 9/9). E.3.3 then qualified the isolated Fix1 candidate: 41 compiler-produced PEs independently verified, 400 direct IAT call sites mapped, and 3 Windows loader probes passed. Fix1 source SHA-256 `3fc07abc876686820569a30b078a57dc34638a505a9df8f2232114ad07cd9d13`; transformation module SHA-256 `f3405c791f08881b0f59a342f097f58ae883c2c598ef14f435415b96a026304b`; audit artifact ID `15491574939`, ZIP SHA-256 `a977485b61a99fdb7d538b0bf51e73e29205806ee5a62564eaf0d96f36c36125`.
- E.3.3 disposition is QUALIFIED_CANDIDATE only. It explicitly keeps promotion_authorized=false, baseline_replacement_authorized=false and DevAgent readiness BLOCKED. E.4 historical M6/Fix1 adjudication and owner baseline selection remain open. Keep issue #9 OPEN; do not merge PR #6 or promote Fix1.

### B2 / Issue #10 - Milestone 7A
- Latest default-branch Windows evidence available is run `46366900353`, job `windows-stage7a` / `141674577333`, SUCCESS 23/23 on `66f44eaa354df93e373b02d81ccced002b3ec56a`. The current default tip is four documentation-only commits later; compiler/test/workflow blobs are unchanged. The commit-run lookup returned no push-run entry for the current documentation tip, so no run on `4b0a4c235622cde49216309138b97360b7d056f8` is claimed.
- Inventory: 8 positive runtime cases, 12 negative parser/type diagnostics, 3 instruction-presence checks; 23 passed, 0 failed. The instruction checks do not decode/validate rel32 branch destinations. PR #6's same-head Stage 7A run `44700641419` also passed 23/23. User-local Stage 7A acceptance remains NOT REPORTED. Keep issue #10 OPEN.

### B3 / 7B proposal and self-hosting
- PR #5 remains OPEN / UNMERGED at `0b8dee87b699eabcaaac37f111686231fb29a82c`, DIVERGED 2 ahead / 77 behind. Run `44693097619` passed Stage 7A 23/23 and Stage 7B 32/32 (15 positive, 13 negative, 4 instruction checks); no 83-case baseline ran on that head.
- 7B remains user-approved scope but not implemented on default. Retain the bounded 39-case proposal: 20 positive, 15 negative, 4 instruction checks; same-head gate 83 + 23 + 39 = 145. Add dynamic-variable-left AND/OR skip/evaluate side-effect tests, Boolean function argument/return rejection, a three-level nested-loop target case, and rel32 target decoding. The unknown-left constant evaluator's conservative RHS analysis is not a demonstrated short-circuit defect. PR #5's test harness currently deletes `Build/Stage7BTests`; any successor must use a uniquely owned temporary directory and preserve unrelated files.

### H1 / Issue #1 and H.4.0 / Issue #58
- On PR #122 head `63e56aafc433e291a5432798a722f9e9263a0a1c`, run `46655599487` SUCCESS: H.4.0-B stack-probe/unwind 6/6; runtime ABI PASS; H.4.0-C typed ABI planner 59/59 plus signature-driven and native imported Win64 call marshalling PASS; H.4.0-D.1 36/36, D.2 11/11, D.3 18/18, D.4 11/11, D.5 11/11 (87/87). These are candidate-branch results, not default-branch ABI acceptance. Keep issues #1 and #58 OPEN pending owner review, promotion and final same-head qualification.

### Native SharnouDevAgent / Issue #14
- On PR #122 head, DGA-GFX 0.5A-G passed 119/119; 0.5H.1 19/19, H.2 28/28, H.3 21/21; combined DGA-GFX 0.5A-H.3 evidence is 187/187. This qualifies those candidate regression suites, not a complete autonomous agent.
- PR #7 remains OPEN / DRAFT at `ac3849800412b1208acb540ef090ffb3ac0455ca`, 9 ahead / 77 behind. Run `44758761226` built and ran its native test orchestrator with process exit 0; it is not an AI source-generating agent. PR #18 remains OPEN / DRAFT at `ffd6dc9bd7ea086d01d79d89b7675629e41f6ada`, 203 ahead / 22 behind; its current head has no new exact-head security acceptance. The local model artifact lock still has tokenizer and tokenizer-config revision-pinned hashes pending; no qualified local inference, persistent worker/checkpoint/recovery, production broker acceptance, Windows-host deployment or restart proof exists. Keep issue #14 OPEN and model-facing execution DISABLED.

### Run disposition
- No compiler source, tests, fixtures, build scripts, Engine or game files changed; no workflow was dispatched; no native build/test was run by this scheduled review. Only status documentation and linked issue records are being updated.
- Next bounded engineering dependency: owner-controlled E.4 adjudication of the preserved original M6 failure versus the isolated Fix1 candidate; then a separate authorization for a same-head 83 + 23 + 39 qualification. Until then, 7B remains proposal-only and no source write or workflow dispatch is authorized.


## H.4.0-E.3.6.2 — Independent AMD64 decoder architecture (2026-12-02)

- Tracking issue: [#127](https://github.com/Sharnou/Sharnou-Compiler/issues/127).
- Exact starting default HEAD: `0204cdb41d9b5c05e8cb413c9b36c843b21d9d24`; review branch: `audit/h4-e36-2-decoder-contract`.
- E.3.6.1 source-provenance package SHA-256: `893485e95088b83bbe7ffbf4836eedf9998c7263b3af3b6e8b8e1cadbd8608d6`. Its result is partial provenance pass; upstream builds, decoder adapters, golden-vector runs and semantic comparisons remain blocked/not run.
- Preserve iced-x86 v1.21.0, Zydis v4.1.1 and Zycore v1.5.2 at the exact pinned commits/tree-inventory digests recorded in Issue #127. They are not to be removed or silently upgraded. Keep them as independent source/reference implementations and reverse-engineering inputs; do not introduce them as hidden Sharnou build/runtime dependencies.
- Proposed Sharnou-owned engines: Decoder A (table-driven) and Decoder B (independent staged state machine), with only a versioned normalized output contract/test harness shared. Expected results are a third source of truth and must be independently derived from architectural documentation and reviewed evidence.
- No decoder implementation starts before E.3.6.3 freezes expected AMD64 vectors.
- Restrictions: no MSVC, Clang, Visual Studio, MSBuild, CMake, downloaded toolchain, external compiler/assembler/linker, package installation or dependency-resolution bypass. Existing reverse-engineering utilities may be used only after environment inventory and exact executable/version/hash recording.
- Status: architecture artifacts proposed for review; no source/runtime/build/Windows execution claims. PE verifier, RE-5, frozen 83/83 baseline, historical failure evidence and promotion gates unchanged.


## SIES 1.0 — Sharnou-wide independent engineering standard (2026-12-02)

- Proposed central standard added at `Docs/SHARNOU-INDEPENDENT-ENGINEERING-STANDARD.md` on draft PR #128.
- Applies a common governance framework to Compiler, Engine, IDE, Graphics Compiler, DevAgent and Honour War without pretending they have already adopted it.
- Repository-by-repository gap assessments and adoption records remain future work. No other repository modified; no project marked SIES compliant.


### H.4.0-E.3.6.2-R1 - Windows source-encoding workflow defect

- Four failed PR #128 runs (46847102399, 46847738980, 46848021154, 46848923781) failed identically in `Verify source encoding`: the workflow rejected valid UTF-8 non-ASCII bytes in `Docs/AI-DEVELOPMENT-PLAN.md`. Stage 7A was skipped; no compiler failure was demonstrated by those runs.
- Corrected by adding strict UTF-8/no-BOM validation and four in-memory regression cases in `Tests/Test-SourceEncoding.ps1`; workflow paths were normalized to standard PowerShell relative paths.
- Corrected exact-head Windows run [46856299966](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46856299966) passed: validator 4/4; repository files 30/30; Stage 7A 23/23; combined PASS; no failed/skipped required steps. Exact head: `6f9a96d66b7c850ffc49eee26c74a35c93f1f75e`.
- Historical failed runs remain unchanged. Classification: ROOT CAUSE IDENTIFIED / CORRECTED-HEAD WINDOWS CI PASS. No compiler source, PE verifier, baseline, RE-5, decoder or corpus changes.
- Next: E.3.6.2-R2 contract/schema consistency audit, then R3 owner-acceptance package. E.3.6.3 corpus freeze and decoder implementation remain gated by E.3.6.2 acceptance.


## H.4.0-E.3.6.2-R2.1/R2.2 - Decoder status and byte-boundary contract findings (2026-12-02)

**Disposition:** DESIGN DRAFT GENERATED / STATIC REVIEW ONLY / OWNER ACCEPTANCE PENDING.

- Starting review head: `c8df3864053aa4d4e3386e052429120dbb5acf9e` (`audit/h4-e36-2-decoder-contract`). Tracking issue: [#127](https://github.com/Sharnou/Sharnou-Compiler/issues/127).
- Finding R2-01 (status conflation): the legacy `VALID/INVALID/TRUNCATED/UNSUPPORTED` union conflates input completeness, architectural validity, and decoder implementation support. It is superseded by independent fields: `input_completeness`, `architectural_validity`, and `decoder_support`.
- Finding R2-02 (feature conflation risk): CPU feature availability is not the same as whether an encoding is architecturally defined or whether this decoder implements it. A separate `feature_eligibility` dimension is defined; exact feature-profile semantics remain R2.3.
- Finding R2-03 (ambiguous consumption): prior `consumed_length` and `consumed_bytes` semantics did not state whether invalid/truncated candidate bytes could be advanced over. The draft reserves `instruction_length` for complete architecturally valid encodings only and makes invalid/truncated/indeterminate results non-advancing.
- Finding R2-04 (15-byte boundary): AMD APM 24594 Rev 3.37 (July 2025), §§1.1.1-1.1.2, confirms the 1..15-byte instruction limit and #GP for exceeding it. The design distinguishes exact 15-byte valid instructions, trailing bytes, incomplete 15-byte windows, and supplied windows that prove an overlength candidate. The decoder must not inspect offset 15 or later.
- Finding R2-05 (recovery): a next address cannot be manufactured from bytes examined on invalid/truncated input. Core decoding stops on invalid, requests more input on truncated, and uses no automatic bytewise recovery. Any future resynchronization is an explicitly identified scanner heuristic.
- New artifact: `Docs/H4.0-E.3.6.2-R2.1-R2.2-Status-and-Boundary-Semantics.md`.
- Updated artifact: `Docs/H4.0-E.3.6.2-Decoder-Architecture.md` marks the old status proposal as superseded; `Docs/H4.0-E.3.6.2-Decision-Record.json` records R2.1/R2.2 draft status and defers schema creation.
- No formal schema, validator implementation, decoder source, corpus vector, compiler code, PE verifier, RE-5, baseline, workflow-policy, or external toolchain change. Windows decoder execution: NOT RUN. R2.1/R2.2 owner acceptance: PENDING.
- Remaining R2 dependencies: R2.3 feature/vendor profile; R2.4 provenance and lifecycle; R2.5 canonicalization/address arithmetic; R2.6 schema/semantic tests; R2.7 cross-artifact consistency and owner acceptance.

The design draft does not authorize Decoder A/B implementation or E.3.6.3 corpus freeze.


### R2.1/R2.2 final draft-head Windows workflow evidence - 2026-12-02

- Exact design head: `40016f978e2bc261b9e91a34efcaace14bf74055`.
- Windows run [46861178513](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46861178513): SUCCESS; all workflow steps successful.
- Strict encoding: 4/4 regression cases; repository scan 31/31 UTF-8/no-BOM.
- Existing Stage 7A: 23/23, zero failed.
- This does not qualify any decoder/schema/corpus behavior. R2.1/R2.2 are still design draft pending owner acceptance; R2.3-R2.7 remain open.


### R2.1/R2.2 refinement finding - syntactic candidate extent

A further contract ambiguity was closed: a parser can establish a complete syntactic byte extent even if the candidate is architecturally invalid or its legality is indeterminate. The contract now records that as `candidate_extent` (DETERMINED / INCOMPLETE / EXCEEDS_15 / UNDETERMINED), separate from architectural `instruction_length`. This preserves parse evidence without falsely declaring an architectural instruction boundary or authorizing advancement. Candidate lengths for invalid forms are not consumed bytes. A 15-byte stream consisting only of prefixes is already provably overlength; no sixteenth-byte read is required. Revision: `R2.1-R2.2-draft-3`; owner acceptance remains pending.


### R2.1/R2.2 revision 3 - final draft-head workflow qualification

- Exact R2.1/R2.2 design head: `faf306f4bdd612a37db3c615ec00cb30301e9c33`; decision record revision: `R2.1-R2.2-draft-3`.
- Windows run [46862177705](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46862177705) passed on that exact head. Repository encoding scan 31/31; Stage 7A 23/23; all workflow steps successful.
- Added `candidate_extent` separately from architectural instruction length; a 15-byte prefix-only sequence is already provably overlength without reading offset 15. No schema, decoder or corpus was implemented or executed. Owner acceptance remains pending.


## H.4.0-E.3.6.2-R2.3 - CPU feature-profile and vendor-variation findings (2026-12-02)

**Disposition:** DESIGN DRAFT GENERATED / STATIC SOURCE CROSS-CHECKED / WINDOWS WORKFLOW QUALIFICATION PENDING.

- Starting head: `a0fdf991fafcfbb4359b6524ca984171429968d0` (`audit/h4-e36-2-decoder-contract`). Tracking issue: [#127](https://github.com/Sharnou/Sharnou-Compiler/issues/127).
- Finding R2.3-01: architecture reference context must be distinct from observed CPU capability. A manual's definition of an instruction set is not evidence that a physical processor or VM guest exposes it.
- Finding R2.3-02: CPUID evidence must preserve the raw query tuple and outputs, with vendor-specific valid-leaf/subleaf and maximum-subleaf preconditions. Missing/unqueried/invalid evidence is UNKNOWN unless an explicit vendor manual rule establishes ABSENT.
- Finding R2.3-03: vendor applicability is distinct from CPU feature absence, architectural validity, and decoder implementation support. Intel/AMD maps cannot be interchanged or inferred from similar names.
- Finding R2.3-04: feature requirement expressions require explicit ALL_OF/ANY_OF/AT_LEAST/version semantics and three-valued evaluation. Intel AVX10 plus discrete VAES is a concrete conjunction; AMD LZCNT/ABM demonstrates vendor-specific mapping.
- Finding R2.3-05: processor-set capability for migratable code uses conservative intersection. Intel hybrid core-type identification is metadata only; actual feature flags remain independently queried. VM guest profiles use guest-visible CPUID, not host features.
- Finding R2.3-06: CPU hardware feature presence is separate from OS-managed state. Intel OSXSAVE/XCR0/AVX-512 and XFD examples require state-context evidence and cannot alter decode validity.
- New artifacts: `Docs/H4.0-E.3.6.2-R2.3-CPU-Feature-Profile-and-Vendor-Variation.md`; `Docs/H4.0-E.3.6.2-R2.3-Feature-Profile-Evidence-Matrix.csv`.
- Updated architecture and decision record; status/plan/register entries are appended after exact-head Windows workflow qualification.
- Official reference revisions identified: Intel SDM Vol.1 253665-093US (Sep 2026); AMD APM Vol.1 24592 Rev3.24 (2025-08-08), Vol.2 24593 Rev3.44 (2026-03-06), Vol.3 24594 Rev3.37 (2025-07-02). Immutable document bytes, errata/change notices and SHA-256 pinning remain E.3.6.3-A.
- No source implementation, CPUID collector, schema, executable validator, corpus vector, decoder, PE verifier, RE-5, baseline, or toolchain change.

Next: R2.4 provenance/review lifecycle, R2.5 canonicalization/address/invariants, R2.6 schema and semantic tests, R2.7 cross-artifact consistency and owner acceptance.


### R2.3 exact-head Windows workflow evidence - 2026-12-02

- Exact design head: `1c6ae64aa91628d7e9c5ed565a3fc0e5f33d99d0`; decision record: `R2.1-R2.3-draft-2`.
- Windows run [46866311467](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46866311467) SUCCESS. Repository source files 32/32 valid UTF-8/no-BOM; source encoding regression 4/4; Stage 7A 23/23; all workflow steps successful.
- This does not execute CPUID capture, feature expression logic, JSON Schema, semantic validator, decoder or golden corpus. R2.3 is a static design draft, not executable semantic qualification.


### E.3.6.2-R2.4 - Binary Provenance and Review Lifecycle - 2026-12-02

**Disposition:** DESIGN DRAFT GENERATED / EXACT-HEAD WINDOWS REPOSITORY WORKFLOW PASS / PROVENANCE SEMANTIC VALIDATION NOT RUN.

- Starting HEAD: `c59a3ce7825ccb3b8031a6cf5148ad190474b04c`; design head: `a087c0ddb5419aab4317674e3358caf313c1524d`.
- Artifact: `Docs/H4.0-E.3.6.2-R2.4-Binary-Provenance-and-Review-Lifecycle.md` (blob `b658f38d46835eae99aedb67afe7d2d8426a8d51`). Decision revision: `R2.1-R2.4-draft-1`.
- Windows run [46868880317](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46868880317) SUCCESS on exact design head; job `143417439763`; all steps successful; 33/33 repository files valid UTF-8/no-BOM; Stage 7A 23/23; zero failed tests.
- Defined distinct SHA-256/Git-object identities, five origin classes, PE image/section/RVA/file-offset/VA/function/unwind provenance, acyclic transformation lineage, exact-head CI evidence binding, append-only lifecycle events and explicit owner acceptance.
- Sole-owner governance is supported; same-person authorship/review must be disclosed and cannot be called independent human review. Independent technical derivation is a separate evidence method.
- The workflow does not execute any R2.4 provenance or lifecycle validator. Executable validation remains R2.6. No decoder, corpus, PE verifier, RE-5, baseline, pinned reference or toolchain change.
- Next: R2.5, R2.6, R2.7 in dependency order.


## E.3.6.2-R2.5 - Canonicalization, checked arithmetic and semantic invariants (2026-12-02)

**Disposition:** DESIGN DRAFT GENERATED / STATIC CONSISTENCY REVIEW PERFORMED / WINDOWS REPOSITORY WORKFLOW PASS / SEMANTIC VALIDATION NOT RUN.

- Starting HEAD `4e902a4dfb541eb111f1f617b9ec9895c85fb8ca`; design/test head `83afc4b7046e42cd2f7f2b24a25aecb1992a016c`; tracking issue #127; PR #128 OPEN / DRAFT / UNMERGED.
- New R2.5 spec blob: `9a2896732f5ab7726061db87cd20050d658ad6c1`; invariant matrix blob: `0a9524e9abb2a74f70af54321436df23bc31d3b5`. Matrix: 45 invariants, 9 columns; 37 unique reason codes all covered by spec.
- R2.5 fixes deterministic SHARNOU-JCS-1/RFC 8785 serialization and record-hash domain separation; canonical bytes, hashes, u64/u32, signed values and timestamps; checked non-wrapping arithmetic; explicit canonicality context; relative/RIP-relative calculation distinctions; checked unique PE RVA/file mapping; R2.1-R2.4 cross-field status, feature, provenance, CI-evidence and owner-lifecycle constraints.
- The negative catalogue covers missing/mismatched instruction lengths, fabricated next addresses, overflow, invalid PE mappings, zero-fill, artifact/span hash mismatch, missing/stale owner events, lineage cycles, malformed canonical values and inconsistent CPUID/OS-state evidence.
- Windows run [46887144284](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46887144284), exact head `83afc4b7046e42cd2f7f2b24a25aecb1992a016c`, job `143481167059`: all steps SUCCESS; encoding regression 4/4; 34/34 repository files valid UTF-8/no-BOM; Stage 7A 23/23; combined PASS.
- The workflow does not execute the R2.5 canonicalizer, hash verification, arithmetic, PE mapping, feature evaluation, provenance/lifecycle validator or semantic invariant tests. R2.5 semantic qualification is NOT RUN; R2.6 must implement and execute those tests.
- Preserved iced-x86 v1.21.0, Zydis v4.1.1 and Zycore v1.5.2. No decoder, corpus, PE verifier, RE-5, baseline, source code or toolchain changes.
- Next: R2.6 strict schema and executable positive/negative/boundary/tampering validation; R2.7 cross-artifact consistency and final E.3.6.2 owner acceptance. Decoder A/B and corpus freeze remain gated.


## E.3.6.2-R2.6 - Strict schema and executable semantic validation (2026-12-02)

**Status:** MILESTONE PLAN GENERATED / IMPLEMENTATION NOT STARTED / WINDOWS EXECUTION NOT RUN. Owner review is deferred until the native Sharnou executable is available, at the user's explicit direction.

- Starting HEAD: a6b514e38390115b5abcd0bba892d4c30d07fd37.
- R2.6 plan: Docs/H4.0-E.3.6.2-R2.6-Strict-Schema-and-Executable-Semantic-Validation.md.
- R2.6 validation matrix: Docs/H4.0-E.3.6.2-R2.6-Validation-Matrix.csv (54 test/acceptance rows).
- Planned Windows host: Windows PowerShell 5.1 and inbox .NET Framework APIs. No Sharnou compiler .EXE is required for contract validation; the script runner itself is not yet implemented.
- Planned local command after implementation: powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File .\Tests\Test-R2.6.ps1.
- No schema/validator implementation, fixture execution or R2.6 Windows run is claimed.
- R2.5 wording "OWNER-ELIGIBLE FOR REVIEW" is withdrawn. R2.5 remains a design draft with repository workflow evidence only; semantic validation was not run.
- No decoder, corpus freeze, PE verifier, RE-5, baseline or prohibited toolchain changes.


## R2.6 milestone-plan commit evidence - 2026-12-02

- R2.6 plan commit: bd2c0e7c31f234caa557de6e84325fa11f0fbc68.
- New R2.6 plan blob: 7fc95d209cf72f75a87da5f1290ad9507e058c79.
- New R2.6 validation matrix blob: a065bbe7ba16cae2e79d6b68471a352a4250e67c; 54 data rows, 7 columns.
- Windows run [46891438934](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46891438934) passed on the exact R2.6 plan commit. Source encoding: 4/4; repository files: 35/35 valid UTF-8/no-BOM; existing Stage 7A: 23 passed, 0 failed; all required workflow steps successful.
- Qualification boundary: this workflow did not run an R2.6 schema, parser, canonicalizer, semantic validator or R2.6 fixtures. R2.6 remains plan generated / implementation not started.
- Corrected the R2.5 disposition: "OWNER-ELIGIBLE FOR REVIEW" is withdrawn. Owner review is deferred at the user's direction until a native Sharnou executable is available. No owner review or acceptance is requested.
- R2.6 will provide a PowerShell 5.1 contract-test harness that does not require SharnouCompiler.exe. Its planned command is not runnable until Tests/Test-R2.6.ps1 is actually implemented and committed.
- PR #128 remains OPEN / DRAFT / UNMERGED. No new PR, merge, decoder, corpus freeze, PE verifier change, RE-5 or toolchain change.


### R2.6 plan final status-head workflow - 2026-12-02

- R2.6 plan and matrix commit: bd2c0e7c31f234caa557de6e84325fa11f0fbc68.
- Plan-head Windows run [46891438934](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46891438934): PASS; source encoding 4/4; repository 35/35 UTF-8/no-BOM; Stage 7A 23/23.
- Persisted status head before this evidence update: 47e4397c74879d9fd4c1da9e00e184aecbac6ab7.
- Exact-head Windows run [46891679758](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46891679758): PASS; source encoding 4/4; repository 35/35 UTF-8/no-BOM; Stage 7A 23/23; all steps successful.
- Neither run executes the planned R2.6 schema/parser/JCS/semantic validator or R2.6 fixtures. R2.6 implementation remains NOT STARTED.
- Owner review remains deferred until a native Sharnou executable exists, per the user's direction. No review request is made.


### R2.6 matrix traceability correction - 2026-12-02

Coverage audit correction: the R2.6 matrix is expanded to 99 data rows: the original 54 general cases plus 45 explicit mapped-negative cases, one for each R2.5 invariant CAN-001..CAN-045. Every mapped row records the original invalid condition and exact expected reason code. This closes the planning traceability gap; it does not imply the fixtures or validator have been implemented.


### R2.6 matrix traceability correction and Windows evidence - 2026-12-02

- Expanded R2.6 validation matrix to 99 data rows and 8 columns.
- The 45 additional negative rows map one-to-one to every R2.5 invariant CAN-001 through CAN-045; each preserves its original invalid condition and expected reason code.
- Static checks confirmed 99 data rows, consistent 8-column shape, 45 unique mapped invariant IDs, and inclusion of CAN-045.
- Exact-head Windows run [46892411399](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46892411399), commit 04e8323ab59b13be780773d4a8c42253bd3a5682: PASS; source encoding 4/4; repository files 35/35 valid UTF-8/no-BOM; Stage 7A 23/23; all workflow steps successful.
- This Windows run executes repository encoding and existing Stage 7A only. It does not execute the R2.6 validator or fixtures; R2.6 implementation remains NOT STARTED.
- Owner review remains deferred until native Sharnou executable availability, as explicitly requested. No review request is made.


## R2.6.1 - Strict normalized AMD64 record schema v1.0.0 (2026-12-02)

- Schema: `Schemas/E3.6.2/normalized-amd64-record.schema.json`; ID `SHARNOU.E3.6.2.NORMALIZED_AMD64_RECORD`; version `1.0.0`; declared Draft 2020-12; contract `R2.1-R2.5-draft-1`.
- Closed v1 envelope and nested record objects now structurally model R2.1/R2.2 decode dimensions and byte boundaries, R2.3 CPU/CPUID/feature/state context, R2.4 artifact/PE/transform/CI/lifecycle provenance, and R2.5 canonical primitive forms.
- All core objects use `additionalProperties: false`; no open extension map is included. State-dependent and cross-record invariants remain R2.6.3 responsibilities.
- Static generation audit only: JSON parse, closed-object checks, required-property checks, local-reference checks and allowed-keyword inventory. No schema runtime or Windows semantic tests have run.
- R2.6 host proposal updated to Python 3.13 standard library, isolated `python -I -S`, at the user's confirmation. No packages or network install; no Sharnou .EXE required. This supersedes the earlier PowerShell-only proposal for R2.6.
- Next: R2.6.2 strict parser/schema-subset validator/JCS canonicalizer. R2.6.3 semantic validation and all 45 CAN-001..CAN-045 negative mappings remain pending.
- PR #128 stays open/draft/unmerged. Owner review remains deferred until native Sharnou executable availability.


### R2.6.1 Windows repository workflow result - 2026-12-02

- Exact PR head `dfdfda17f4b68efbcbf97d6c53afd56c2c21db86`; workflow [46897746706](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46897746706) SUCCESS.
- Windows Server 2025 x64; encoding 4/4; repository 36/36 UTF-8/no-BOM; Stage 7A 23/23; all steps successful.
- The workflow did not execute the schema, Python parser/canonicalizer, semantic validator or R2.6 fixtures. No R2.6 semantic PASS is claimed.
- Next: implement R2.6.2 against schema v1.0.0. Owner review remains deferred until native Sharnou executable availability.


## R2.6.2 - Strict parser, schema subset and SHARNOU-JCS-1 source generated (2026-12-02)

- Added `Tools/R2_6/contract.py` and `Tests/R2_6/test_r2_6_2.py` with 35 unit tests.
- Implements strict raw UTF-8 JSON parsing, duplicate-key rejection before object creation, BOM/NUL/lone-surrogate rejection, safe integer-only numeric rules, UTF-16 JCS key ordering, stable arrays, domain-separated record digest and a fail-closed 21-keyword schema subset validator.
- Consumes schema v1.0.0; no schema mutation is permitted in R2.6.2/R2.6.3.
- Source generated / static review only. Python 3.13 execution and Windows CI have not run. No schema/JCS/semantic PASS claimed.
- Next: execute and repair the 35-case suite; then R2.6.3 semantic validator.


### R2.6.2 runner integration failures and corrections

- Run 46900900199: source-encoding scan rejected valid zero-byte `__init__.py`; fixed with `AllowEmptyCollection` and empty-file regression.
- Runs 46901075983 and 46901293053: source scan passed, but runner Python 3.12.10 was below initial 3.13 minimum. No Python tests ran. The code requires no 3.13-only feature; lower the supported minimum to 3.12 while continuing to support the user's Python 3.13. No installation/download fallback.
- The branch's new push trigger for `audit/h4-e36-2-decoder-contract` is preserved. Next exact-head workflow must execute the Python suite.


## R2.6.2 exact-head Windows execution PASS - 2026-12-02

- Run [46902198847](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46902198847), exact head `23060a4aebc954ad4000b6b1093ce2132304c07b`, Windows Server 2025 x64: SUCCESS.
- R2.6.2 suite: 35/35 passed. Source encoding: 5/5 cases and 42/42 files. Stage 7A: 23/23. All workflow steps successful.
- Python 3.12+ minimum; user Python 3.13 is supported. No install/download fallback.
- Failed attempts 46900900199, 46901075983, 46901293053 and 46902025221 are retained with root causes in session state; fixes were followed by this passing run.
- Scope: strict parser, pinned schema-subset runtime validation and JCS only. R2.6.3 semantic validator and R2.6.4 fixture corpus remain pending. No 45-invariant closure claimed.
- Next: R2.6.3 semantic validator against schema v1.0.0.


## R2.6.3.4 - Exact CI evidence and lifecycle binding

- Implemented caller-supplied CI evidence binding for PASS qualification and OWNER_ACCEPTED events.
- Exact-head Windows run [46910944516](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46910944516), head `ab21d0fb3624a993221f03b6ed1a2bf9f3acd186`: R2.6 120/120, source encoding 5/5, repository 45/45 UTF-8/no-BOM, Stage 7A 23/23; all required steps successful.
- New reason code: `EVIDENCE.TEST_STEP_NOT_PASSED`.
- Deferred evidence no longer reports `ValidationReport.passed=true`.
- Remaining: R2.6.3.5 integration/coverage audit and R2.6.4 executable fixture corpus. Do not claim 45/45 CAN executable coverage yet.
- Owner review remains deferred until native Sharnou executable availability. PR #128 remains OPEN / DRAFT / UNMERGED.


### Final exact-head evidence - R2.6.3.4

The final status head `80d8ff48892cd2f44341ddc3332debeb44db09e8` passed Windows PR run [46911518408](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46911518408): R2.6 120/120, encoding 5/5, repository 45/45 UTF-8/no-BOM, Stage 7A 23/23. R2.6.4 fixture corpus and complete 45-invariant executable coverage remain pending.


### Final status-head run - 2026-12-02

- Final commit `6c3ddeaac2ab41aad10a6d10977977b5b07f51fa`; exact-head Windows PR run [46911929426](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46911929426): PASS; R2.6 120/120; encoding 5/5; repository 45/45 UTF-8/no-BOM; Stage 7A 23/23. PR #128 remains open/draft/unmerged.


### Final repository-head reconciliation

Head `b2afb1e1940c298400bb172a22360205498d763d` passed exact-head Windows PR run [46912331385](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46912331385): R2.6 120/120, encoding 5/5, repository 45/45 UTF-8/no-BOM, Stage 7A 23/23.


## R2.6.3.5 — semantic integration and invariant traceability CLOSED (2026-12-02)

- CAN-001 through CAN-045 are each linked in `Docs/H4.0-E.3.6.2-R2.6.3.5-Invariant-Test-Coverage.csv` to executable negative test method(s), stable reason code(s), positive acceptance control(s) and validator layer.
- Added `Tests/R2_6/test_r2_6_3_5_coverage.py` to the canonical isolated R2.6 runner. It guards the 45-ID order/uniqueness, source-matrix reason-code agreement, negative method presence/reason assertions, positive method presence/assertions and row completeness.
- Repaired schema-to-semantic reason-code mismatches for canonical hashes, bytes hex, fixed-width address encodings and duplicate feature expression operands; added relative-address, processor-set, OS-state, transformation lineage, lifecycle history and guest CPUID-scope regressions.
- Exact source/test candidate `f41bf8f34884ba6fb65f94cc642f4ffc42e0b6a1` passed Windows Server 2025 x64 run [46920307005](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46920307005): R2.6 146/146, source encoding 5/5, repository 46/46 UTF-8/no-BOM, Stage 7A 23/23; all required steps successful.
- Failure runs [46919471124](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46919471124) and [46920086596](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46920086596) remain preserved; all five reported failures were repaired before the final passing candidate.
- **Next:** R2.6.4 executable fixture corpus for the 99-row matrix. Traceability coverage is not corpus completion. No Decoder A/B, corpus freeze, PE verifier, RE-5, compiler promotion, PR merge or default-branch change. PR #128 remains open/draft/unmerged; owner review remains deferred until native Sharnou executable availability.
- Audit report: `Docs/H4.0-E.3.6.2-R2.6.3.5-Invariant-Test-Coverage-Audit.md`.


## R2.6.4 — executable 99-row validation fixture corpus CLOSED (2026-12-02)

- Exact final PR head `cc77163c120e67ac9a6f81e16c510f813489eecc`, Windows Server 2025 x64 run [46924966227](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46924966227): SUCCESS.
- Integrated R2.6 test suite: 168/168; encoding 5/5; repository 49/49 UTF-8/no-BOM; Stage 7A 23/23. All required steps successful.
- 99-row fixture manifest at `Tests/R2_6/fixtures/r2_6_4/fixture-manifest.csv`, one manifest entry per R26-001..054 and R26-CAN-001..045 matrix row.
- Manifest audit enforces row ordering/uniqueness, authoritative matrix metadata, executable method references, exact reason assertions, positive assertions and preservation of R2.6.3.5 CAN coverage.
- Ten fixed instruction-byte vectors test normalized-record consistency only. The R2.6.4 harness exercises PowerShell 5.1, exit 0/3/4 and repeat determinism.
- Failed prequalification [46924407972](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46924407972) is preserved with causes and repairs in the milestone audit report.
- **Next:** R2.7 cross-artifact consistency. No decoder A/B, decoder corpus freeze, PE verifier promotion, RE-5, compiler promotion, PR merge or default-branch change. PR #128 remains open/draft/unmerged; owner review remains deferred until native Sharnou executable availability.
- Audit: `Docs/H4.0-E.3.6.2-R2.6.4-Executable-99-Row-Fixture-Corpus.md`.


## R2.7.1 — Contract identity and fixture exit-code reconciliation

**Status:** SOURCE CHANGES IMPLEMENTED / WINDOWS QUALIFICATION PENDING.

Root-cause defects and corrections:
1. `FIXTURE_INTERNAL_ERROR` previously fell through to exit 4. It now maps to exit 3, matching the R2.6 specification's validator-internal-error category.
2. `UNKNOWN_FIXTURE` now maps explicitly to exit 4 (fixture harness failure).
3. Unknown error classes default fail-closed to exit 3.
4. The schema's identity and version const were 1.3.0, but its description still said 1.0.0. The description is synchronized without changing structural semantics.
5. The R2.6.2 document's forward reference to schema 1.0.0 is corrected to 1.3.0; historical 1.0.0 evidence remains historical.
6. The decision record's current status/schema version had not been reconciled with completed R2.6.4; its current status and schema revision history are updated.

New executable checks: isolated suite `Tests/R2_7/test_r2_7_1.py`, runner `Tests/Test-R2.7.py`, plus two exit-path regressions added to the existing R2.6.4 suite. Windows workflow now includes the R2.7.1 runner. Exact-head Windows qualification is required and remains pending until inspected.

**Next:** qualify R2.7.1 on the exact final PR head; proceed to R2.7.2 only after pass. Keep PR #128 OPEN / DRAFT / UNMERGED. No Decoder A/B, corpus freeze, PE verifier promotion, RE-5, compiler promotion or default-branch update.

### R2.7.1 candidate qualification — 2026-12-02

- Corrected `FIXTURE_INTERNAL_ERROR` to exit 3 (validator internal error) and `UNKNOWN_FIXTURE` to exit 4 (test-harness failure). Unsupported capability remains 3; fixture expectation mismatch remains 4.
- R2.7.1 cross-artifact suite passed 9/9 on exact candidate head `75766b8670830c7a8ee6abf1258492de6a9b6f54`, Windows run [46932818353](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46932818353).
- Same run: integrated R2.6 170/170; source encoding 5/5; repository 55/55 UTF-8/no-BOM; Stage 7A 23/23; all workflow steps successful on Windows Server 2025 x64.
- Failed attempt [46932730105](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46932730105) remains recorded; 7/9 R2.7.1 assertions passed and the two literal-text expectations were repaired before the successful candidate.
- Documentation/status head `2d0ddcbf2af89751c9831de5c33666835d777645` passed [46933011040](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46933011040). The subsequent decision-record status update has its own exact-head qualification requirement.
- Next dependency gate: R2.7.2 architecture-to-contract-to-schema crosswalk. Full R2.7 remains open; PR #128 remains OPEN / DRAFT / UNMERGED.


## R2.7.2 — Architecture-to-Contract-to-Schema Crosswalk — generated / qualification pending

**Status:** IMPLEMENTED AS A MACHINE-CHECKABLE CROSSWALK; exact final-head Windows qualification pending.

The crosswalk comprises 86 rows: 41 high-level requirements across R2.1–R2.5 and CAN-001..CAN-045. Its JSON and CSV artifacts bind schema paths, semantic/structural validator symbols, reason-code identities, 45 invariant rows, their regression method references, and the corresponding R2.6.4 fixture manifest IDs. The audit verifies source Git blob identities, schema JSON Pointers, function/method existence and 99-row manifest preservation.

Known boundaries explicitly remain open: no native decoder physical-read proof; no live CPUID capture; full source-backed Intel/AMD mapping registry and official manual-byte package incomplete; artifact/tool/source byte validation conditional on supplied bytes; external parent-record/history-anchor resolution outstanding; a standalone reason-code registry is R2.7.3; the JSON Schema implementation is a strict subset, not full Draft 2020-12 conformance.

**Next:** run the combined R2.7.1 + R2.7.2 test suite on Windows for the exact final PR head, inspect all steps/logs, repair any proven defect, and only then begin R2.7.3. Keep PR #128 OPEN / DRAFT / UNMERGED. Do not implement/promote Decoder A/B, freeze the decoder corpus, change/promote the PE verifier, authorize RE-5, promote the compiler, merge or update the default branch under this milestone.


### R2.7.2 candidate exact-head qualification result — PASS

- Exact candidate head `105366f68875f75e27cbca45d83ee71d2e0b252f`; Windows run [46972254637](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46972254637) succeeded on Microsoft Windows Server 2025 / `windows-2025-vs2026`.
- R2.6 170/170; R2.7.1 + R2.7.2 22/22 (R2.7.2 13/13); encoding regressions 4/4; repository files 57/57 UTF-8/no-BOM; Stage 7A 23/23; all workflow steps successful.
- Final documentation/evidence head remains subject to its own exact-head Windows requalification. Do not promote R2.7.2 to owner-accepted status solely from the candidate run.
- Next after final-head pass: R2.7.3 — Reason-Code Registry & Fixture Coverage Closure. All separate no-promotion/no-merge gates remain in effect.


### R2.7.3 candidate exact-head Windows qualification — PASS

- Exact candidate head `fd60c7128ec105b29364559dc04d39e1b72a945d`.
- Windows workflow [46977189793](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46977189793) succeeded on Microsoft Windows Server 2025 / `windows-2025-vs2026`.
- R2.6 170/170; R2.7.1–R2.7.3 77/77; repository encoding 60/60 UTF-8/no-BOM; Stage 7A 23/23; all workflow steps passed.
- Registry covers 70 reason/deferred identifiers, all 99 fixture rows and CAN-001..CAN-045. Each reason identifier has an executable test-method reference. The source integrity test compares the checked-out file against its committed Git blob and verifies clean-filter bytes.
- The decoder read-boundary protocol now includes one-byte DR0–DR3 watchpoints for every in-page quarantine byte, calibrated on suspended Windows worker threads, plus PAGE_NOACCESS guards. This closes the protocol's pointer-alignment observation gap but does not constitute native decoder execution.
- Native memory-read qualification remains BLOCKED pending actual Decoder A and Decoder B exports. Missing decoders must not be represented as pass or skip.

**Current status:** candidate R2.7.3 pass; final documented-head requalification pending. Next after final-head pass: R2.7.4 — Reference & Provenance Identity Reconciliation, followed by R2.7.5 — Evidence-Binding and Closure Audit. PR #128 remains OPEN / DRAFT / UNMERGED.


### R2.7.4 — Reference & Provenance Identity Reconciliation — implemented / candidate pass with two medium evidence-retention findings

Generated:
- `Docs/H4.0-E.3.6.2-R2.7.4-Reference-Provenance-Identity-Registry.json`
- `Docs/H4.0-E.3.6.2-R2.7.4-Reference-Provenance-Identity-Registry.csv`
- `Docs/H4.0-E.3.6.2-R2.7.4-Reference-Provenance-Identity-Reconciliation.md`
- `Tests/R2_7/test_r2_7_4.py`

The independent connected-GitHub recheck on 2026-12-02 found exact release-tag/commit identity for all three preserved references: iced-x86 v1.21.0, Zydis v4.1.1 and Zycore v1.5.2 (3/3 identical comparisons). All 13 selected upstream source/license/build/API files were re-fetched at their pinned commits; the byte counts, Git blob SHA-1 values and SHA-256 values match E3.6.1's source-hash table 13/13. The Zydis `dependencies/zycore` gitlink is mode `160000` and equals the exact pinned Zycore v1.5.2 commit. Commit/tree/blob/file/archive/inventory/package hashes are represented as distinct domains.

Two MEDIUM discrepancies are explicitly retained OPEN:
1. **R274-D-001:** all eight historical E3.6.1 `SHA256SUMS.txt` entries differ from the current tracked file bytes; LF, CRLF, BOM+LF and BOM+CRLF encodings were all checked and none matched. Cause remains unknown. Do not rewrite the old sidecar without recovering the original bytes and documenting a versioned repair.
2. **R274-D-002:** the complete canonical per-entry recursive tree-inventory manifests are not retained. The existing tree root IDs, counts, non-truncated status and inventory SHA-256 digests are cross-reconciled but are not independently recomputed by R2.7.4.

All three raw upstream source archive SHA-256 values remain NOT OBTAINED. The inherited E3.6.1 package SHA-256 is not rehashed because the archive is not present. No third-party dependency/toolchain was downloaded, installed, built or executed. The historical report's unsigned-commit statement is carried forward, not independently reverified. The Windows regression suite is offline; it does not execute external decoders.

The combined R2.7 runner and Windows workflow now include R2.7.4. Exact final-head Windows qualification is pending after the complete status/document update sequence.

**Next:** R2.7.5 — Evidence-Binding and Closure Audit. Resolve or explicitly adjudicate R274-D-001 and R274-D-002, bind all test claims to exact commit/workflow/run/attempt/job/runner/test inventory/counts, and qualify the final documented branch head. Full R2.7 remains incomplete until R2.7.4, R2.7.5 and all overall evidence-closure requirements pass. PR #128 stays OPEN / DRAFT / UNMERGED.


### R2.7.5 — Evidence-Binding and Closure Audit — implemented / final exact-head qualification pending

R2.7.5 has been generated. Its canonical registry and audit report are:
- `Docs/H4.0-E.3.6.2-R2.7.5-Evidence-Binding-Registry.json`
- `Docs/H4.0-E.3.6.2-R2.7.5-Evidence-Binding-and-Closure-Audit.md`

Two R2.7.4 discrepancies are now CLOSED:
- **R274-D-001:** the prior eight-checksum mismatch was a false positive. Correct SHA-256 over the canonical Git blob payloads matches the historical E3.6.1 `SHA256SUMS.txt` entries **8/8**. R2.7.4's audit helper was non-conforming, and its Windows test compared worktree bytes to Git-object checksums. The old sidecar is preserved unchanged.
- **R274-D-002:** all three complete recursive Git-tree manifests have been regenerated, committed and re-hashed; each reproduces the historical E3.6.1 inventory digest exactly.

The workflow now captures R2.6, R2.7, encoding and Stage 7A logs. After tests succeed, it creates and uploads a final-head evidence artifact containing commit/tree, run/attempt/workflow/job/runner identity, test counts, log hashes and canonical Git blob bindings for the selected tracked source/evidence inventory. The numeric Actions job ID is resolved after completion via the run-jobs API using the exact run ID and job name.

**Final qualification is pending** until the final documented branch head completes the Windows workflow, all steps pass, the artifact uploads and its recorded `workflow_run.head_sha` equals that exact branch head. Full R2.7 remains INCOMPLETE until the final evidence closure and all remaining gates pass. Native Decoder A/B physical memory-read qualification remains NOT EXECUTED / NOT QUALIFIED; raw upstream source archive SHA-256 values remain NOT OBTAINED. PR #128 stays OPEN / DRAFT / UNMERGED.


## R2.7.6 — Final Evidence Register Synchronization

- Prior R2.7.5 exact-head qualification: run 46986032898, head `8593a6c4dceac160eb9ffd2fb5c1f6e9120fd0f6`, job 143839867865, SUCCESS; same-head PR run 46986043111/job 143839905415 SUCCESS.
- R2.6 170/170; R2.7.1–R2.7.5 112/112; source encoding 5/5; repository 65/65 UTF-8/no-BOM; Stage 7A 23/23; 74 source bindings.
- R274-D-001 CLOSED (8/8 canonical Git blob checksum matches); R274-D-002 CLOSED (3/3 rebuilt tree inventories).
- Exact evidence archive JSON was mirrored and digest-pinned in `Evidence/H4.0/E3.6.1/R2.7.6/`; the durable summary is `Docs/H4.0-E.3.6.2-R2.7.6-Final-Qualification-Record.json`.
- R2.7.6 adds ten evidence-reconciliation regressions and requires exact-head Windows requalification on its own final commit. Do not mark full R2.7 complete from the predecessor run.
- Remaining: owner acceptance, native Decoder A/B implementation and physical-read proof, official source PDF byte hashes/errata, golden corpus freeze, native RE-5 and all promotion gates. No PR merge or default-branch update.


### R2.7.6 prequalification correction

Run 46990420469 on head `9e56af6329e30a6a7fbb9083f195e1a1b0ce842b` failed R2.7 with 17 assertions (R2.6 passed 170/170; R2.7 ran 122). Root cause: four changed-source Git blob identities were stale in each R2.7.2/R2.7.3 registry, producing 16 combined cross-artifact assertions, plus one stable evidence-writer diagnostic phrase mismatch. The ten new R2.7.6 test cases passed. Corrective work updates both registries with prior IDs retained in reconciliation history and restores the stable diagnostic prefix. Keep the failed run as historical evidence; exact-head Windows qualification is still required.


## H.4.0-E.3.6.2/R2.7.7 — qualification reconciliation and DPRB-PROTOCOL-2 amendment — 2026-12-03

- R2.7.6 final exact-head qualification: PASS on 61f4d3fbfe062cbc6bbb268feb4a0ce80f5977a4; Windows run 46990968374/job 143857523404 and same-head PR confirmation 46990974571/job 143857546808. Full R2.7 remains INCOMPLETE pending owner acceptance.
- The first R2.7.6 attempt 46990420469 remains immutable historical FAILED evidence (17 traceability/diagnostic assertions); the corrective head passed all 122 R2.7 tests.
- DPRB-PROTOCOL-2 records a defect in the original adapter test protocol: watching bytes 15..request_length-1 did not prove the caller's logical request end because reads could land in readable page padding before PAGE_NOACCESS. The revision adds a separate request-end quarantine sweep for lengths 0..64 and all 16 alignments, while retaining the independent 15-byte architectural-window-excess sweep. Two executable static tests bind the text protocol to the registry. This is not a hardware execution pass.
- Native status remains BLOCKED / NOT RUN: Decoder A/B exports and native pointer+length ABI are absent, golden corpus not frozen, physical-read guard/watchpoint suite not executed. Existing file/scratch helper routines are not decoders.
- Next: exact-head Windows qualification of R2.7.7 changes, then E.3.6.2 owner disposition and E.3.6.3-A official document-byte/errata pinning. Keep PR #128/#130 OPEN / DRAFT / UNMERGED; do not change PE verifier or run RE-5.


## 2026-12-03 — R2.7.8 qualification and E.3.6.3-A1 Intel source evidence

- Owner approval/signature is not an engineering prerequisite. R3 evidence-only adjudication supersedes older owner-disposition language; no owner approval is claimed or generated.
- Exact R2.7.8 head `68471f0e74ba8a389c37f6f1c759ce00ae722148`: Windows push run 47002589324/job 143898966478 and same-head PR run 47002596647/job 143898992466 both SUCCESS. R2.6 170/170; R2.7.1–R2.7.8 129/129; encoding 5/5; repository 74 UTF-8/no-BOM; Stage 7A 23/23; evidence binding 89 files. Artifact 15670771807; ZIP SHA-256 `01f158f9785cd5325990058a0d97fc8289c6cc45467c722e75a5d7ea1dd2eb2b`; JSON SHA-256 `1f4fd4954b61bdce148183e989285a509b15f00a3c737573a922a7ca37a64a12`.
- Intel SDM Volumes 2A–2D revision 093 were acquired and independently re-fetched with matching SHA-256 and byte lengths in source-pin run 47001957067; 14/14 PowerShell 5.1 source-manifest tests passed. Raw PDFs were not retained or uploaded. Exact identities are in the R3 source register.
- Source scope remains partial: Intel Vol1/3A–3D and change/errata remain unresolved; 085/084 document-change mismatch remains; AMD volume revisions and source-use rights review remain open. No vector corpus is frozen.
- Next technical actions: E.3.6.3-A2 remaining Intel source pinning; E.3.6.3-A3 AMD source identity/terms or formal source deferral; B schema/scope; C specification-derived vectors; D evidence-qualified corpus freeze. E.3.6.4-ABI proceeds in parallel. Decoder A/B and hardware physical read proof remain gated.
- PR #128 and #130 remain OPEN / DRAFT / UNMERGED. No default branch change, PE-verifier promotion or RE-5 execution.


## 2026-12-03 — A2 Intel source-set byte pin and document identity closure

- E.3.6.3-A2 Windows source workflow run 47058020890/job 144086196663 SUCCESS; 21/21 PowerShell 5.1 tests including parser checks; 11/11 Intel PDFs acquired; 11/11 independent second retrievals matched exact byte length and SHA-256.
- Metadata artifact 15694994800; ZIP SHA-256 `3a5a98f7d977817efa468f3ed95841a2cbba6ef4da1ddff646810e0af9fe9297`; manifest SHA-256 `68c9f7a7b623821436938e3b687816fd7a1e81caaf99b729fbbca271c46b3d24`; independent-verification SHA-256 `806568b65aba93332ab1575b455b1a4ec45774a2e89d94efdcca815125499c09`. No raw PDF is persisted or uploaded.
- Intel source set: Volume 1, 2A–2D, 3A–3D, Volume 4, Documentation Changes 252046-085. Exact byte identities are recorded in the R3 source register and A2 report.
- The former 084/085 discrepancy is CLOSED from the original PDF, not guessed: official cover page 1 is Document Number 252046-085, September 2026; revision-history page 7 records -084/June and -085/September 2026.
- Exact-head Stage 7A head 942ad1001b36bd49413635262a3219cdba848335, push run 47058020872/job 144086197318 SUCCESS; R2.6 170/170, R2.7 129/129, encoding 5/5, 75 repository files, Stage 7A 23/23, 90 source inputs. Artifact 15695503800; ZIP digest `ecdd87b221275287acfd22b71359c27f1d627f37ccb827a831a07853361ea504`; JSON digest `5a74693838eb1e1088bd32e1f70ef52dd91ca7dd20ef59e4e34bdca85b635250`.
- Remaining Intel task is family/model Specification-Update applicability, not the core SDM byte set. AMD APM volume identities/terms remain open. No vectors/corpus freeze/Decoder A/B/physical-read proof are claimed.
- Next: E.3.6.3-A3 Intel Specification-Update applicability; A4 AMD source identities/terms; B vector schema; C derived vector set; D frozen corpus; parallel E.3.6.4-ABI.
- No owner approval is required or claimed. PRs remain open/draft/unmerged; no default-branch change, PE-verifier promotion or RE-5.


### Final A2 source evidence reference

The final A2 source-pin workflow run is 47058584672/job 144088066442, success, 21/21 PowerShell 5.1 tests and 11/11 independent re-fetch checks; exact source tool head `88c538f78597a5c9f42a58bf596952c9664cd822`. Artifact 15695639245, ZIP digest `b479209c99cf61b30c231a6bab0ba5a829a2dfc449696c60f8c044f8ffe60477`, manifest digest `b67824995c89a8e3bb48fd8d5f7dea3b021c77fdb1ff545e5cdea3ceacf09b2c`, verification digest `26f07b78df52f4dc12a0209ceb4f58e0009e4aeab575759c15e6f60b8e4a626d`. This supersedes the prior A2 workflow/artifact references for current status.


## E.3.6.3-A3.0 — applicability contract and exact-head qualification

The A3.0 profile-separation contract and discovery register are committed on the active review branch. The technical gate is evidence-only; no owner approval is claimed or required.

Exact head `345b9e0ae57281c311aa40299150b5364489bd34`, tree `657f115c577d3a50d0c8c7faf9848ad562149fbb`, Windows Stage 7A run 47060322077/job 144093905050 SUCCESS: R2.6 170/170, R2.7 132/132, encoding 5/5, 77 UTF-8/no-BOM, Stage 7A 23/23, source evidence 92 paths. Artifact 15697536524, ZIP SHA-256 `4860e6c850544e73ced1218950e14f971c0612c2f69d2e65bee480523ed50dff`; embedded JSON 30,036 bytes SHA-256 `8d25be3ecc5de225928e95584ab71fe8a6dbf54fddd22f3a534061791cf02d21`.

The A3.0 contract separates vendor/mode/architectural feature decoding from product/stepping-specific errata. Three current Intel EDC Specification Update candidates are recorded as metadata-only discoveries: 682436 Rev041 (12th Gen Core), 792254 Rev026 (Core Ultra Processor) and 834774 Rev025 (Core Ultra Series 2). The PDFs have not been downloaded or byte-pinned yet; hashes/byte lengths remain null. No CPU SKU is selected by A3.0, no errata item has been adjudicated and no vectors are derived.

Next: A3.1 byte-pin relevant Intel updates; A3.2 classify every potentially decode/feature-affecting item and bind CPUID/stepping applicability; A3.3 finalize CPU feature-profile mapping. Then A4 AMD per-volume/terms, B vector schema, C vectors, D corpus freeze; E.3.6.4-ABI in parallel.


## E.3.6.3-A3.1 — PASS for three initial Intel product Specification Update source seeds

- Source workflow 47061212933/job 144096897121 SUCCESS, 22/22 Windows PowerShell tests; fourteen-document combined Intel manifest acquired and independently re-fetched 14/14.
- Newly pinned:
  - 682436 Rev041: 1,394,316 bytes, SHA-256 `fd9a1a7765d25aef72bf5883b9524f8652e4af5d088b033a01b4d0fd598a02a7`.
  - 792254 Rev026: 1,276,680 bytes, SHA-256 `281466c1d6a65aff00937e5ed1e9034ed13705bd5020d50ee8dabe92c9c94f6a`.
  - 834774 Rev025: 1,373,186 bytes, SHA-256 `1dda00ee76a3f8ac87e6127e31ec935c2ea90e9200f53b95d30599c3049758d7`.
- Artifact 15696673899; ZIP SHA-256 `9e013f772f71bce6ceb7db7f1bfa072f32eac0b20c8e6a398ea444aad6307be3`; manifest SHA-256 `799ae80dd060ec3bb24ca7a0ce3fd0a915a57d73c1439ee0594a0a28c3af3936`; independent-verification SHA-256 `85c4f5800327c3f2e7308984a6b20ae5367cd497687da22faef5e8c3fb77e6d8`. No raw PDFs persisted/uploaded.
- Stage7A source head 6b650951e5e295552e186ff030fc78200fe6f213, run 47061212959/job 144096896515 SUCCESS; R2.6 170/170, R2.7 132/132, encoding 5/5, 77 UTF-8/no-BOM, Stage7A 23/23, 92 source bindings. Artifact 15695998963, ZIP SHA-256 `3480592cf2673037d1a24b9435ef62983697f7b477fc5e28b4539a878d224e14`.
- Scope remains limited to the three seed docs; not an exhaustive Intel product-update inventory. CPUID table transcription, independent review and item-level errata adjudication remain pending. No SKU selected, no vectors/corpus freeze.
- Next A3.2 CPUID/stepping transcription + independent review; A3.3 item-level decode/feature impact; A3.4 catalog coverage. Then A4 AMD APM terms and byte pins, B schema, C vectors, D freeze; E.3.6.4-ABI in parallel.


## A3.1 final evidence reference — 2026-12-03

A3.1 seed byte acquisition workflow run 47061212933/job 144096897121 passed 22/22 and 14/14 independent raw-byte checks. Three new Intel product update byte identities are in the A3 register/report. Artifact 15696673899, ZIP SHA-256 `9e013f772f71bce6ceb7db7f1bfa072f32eac0b20c8e6a398ea444aad6307be3`.

The final register/report/test head `316ecdec33e296d4a302fb5557d8658c96477f5d` passed Stage 7A run 47062466293/job 144101108785: R2.6 170/170, R2.7 133/133, encoding 5/5, repository 78 UTF-8/no-BOM, Stage 7A 23/23 and 92 evidence bindings. Artifact 15696624521; ZIP SHA-256 `9f1eb216b5a169599ea781864de90cad793dfc2f086f9a9a2fd71440bc25405c`; JSON SHA-256 `e510d52eb7c8dcf0945009b6d56131eaf5f803bf6c74071643c6106d15c48199`.

This does not establish exhaustive Intel product-update catalog coverage or classify errata items. A3.2/A3.3/A3.4 remain open; no product SKU chosen, no corpus vectors/freeze. The evidence-only gate remains in effect, with no owner approval claimed or required.


## A3.2 final exact-head qualification — 2026-12-03

A3.2 is qualified at exact head `a6916aab5b6192e81ccf9b8ff58942446bfe3e91`, tree `608cf05755b5fbbd6099c63d3c02f68a4bd105a1`, Windows Stage 7A run **47065371673** / job **144110887670**: SUCCESS. R2.6 170/170; R2.7 137/137; source encoding 5/5; repository 80 UTF-8/no-BOM; Stage 7A 23/23; source binding 96 paths. Artifact **15698684974**, ZIP SHA-256 `ed5bb08593db3af986b4a65af67e135b8d7c86b3874bdb2d1f09df3516e63314`; embedded JSON 31,249 bytes, SHA-256 `305d2567be6e8c466e74c03ecbc0ac998ac9a85ccf286cd1abbe7bdebac0f0e2`.

The 17 CPUID/stepping rows have exact A3.1 source bindings and passed the distinct bit-string versus mask/shift recomputation. This is not a second human review and is not CPU product qualification.

Next milestone is **A3.3 Item-Level Intel Errata/Clarification/Decode-Impact Adjudication**. A3.4 catalog coverage remains after A3.3. No errata is yet adjudicated, no vectors are derived, and the corpus is not frozen. No owner approval is required or claimed.


## 2026-12-03 — A3.3 targeted Intel errata adjudication and milestone sequence correction

The controlling sequence is A3.0 applicability contract → A3.1 source-byte pinning → A3.2 CPUID/stepping transcription → A3.3 targeted item-level adjudication → A3.4 full Intel Specification Update catalog reconciliation → A4 AMD APM per-volume/source-use disposition → B/C/D. A3.2's 17/17 independent algorithmic field recomputation passed; no second human review is claimed.

A3.3 classifies 16 targeted candidates: 11 product-execution errata, 5 no-decoder-impact controls, zero unresolved inside the candidate set. It does not claim full item-by-item review or catalog closure. A3.4 remains open. ADL004/MTL084/ARL079 missing-#UD behavior does not override CPUID gating; overlength exception-order cases do not alter the 15-byte maximum or memory-span safety. No SKU profile, vector or corpus is selected/created.


## A3.3 exact-head qualification result — 2026-12-03

A3.3 passed exact-head Windows Stage 7A at `d4264d033bbe28faffb1901a0309e3b2b0170f5e`: run 47069429403/job 144124729807 SUCCESS; R2.6 170/170; R2.7 144/144; encoding 5/5; repository 81/81 UTF-8/no-BOM; Stage 7A 23/23; evidence binding 98 inputs. Artifact 15701211357, ZIP SHA-256 `5a80dd484e48f54678d91197560832e4d2f0660314b7f46f32fa0758a451ae7f`; embedded JSON SHA-256 `c1e7b506ef33d8d48d377deae8b8a2f6cb295437991608ac96fe6df2ae5c756a`. Both were independently recomputed; embedded HEAD/tree match.

This ledger covers 16 targeted candidates, not all items in the three source documents. A3.4 is required for full Intel catalog reconciliation. No owner approval, SKU selection, vector derivation or corpus freeze is claimed. No same-head PR event confirmation is claimed.


## Final A3.3 exact-head evidence record — 2026-12-03

Final documentation-bearing HEAD `04c89f810a5eb2097c97bdfd8b4d51f91b263bf5` passed Stage 7A Windows push run 47070123904/job 144127096382. R2.6 170/170; R2.7 144/144; source encoding 5/5; repository 81/81 UTF-8/no-BOM; Stage7A 23/23; 98 exact-head inputs. Artifact 15701361914 / ZIP SHA-256 `98a069e348d14044cd0b0d5286ed032702b55f02bff576294133bb8cd4b8f805`; embedded JSON SHA-256 `6e7fedb188592b218b3ffdab0c211abd30a19e67e982984ee1ddc64ca57a7194`. Independent digest recheck passed. No separate same-head PR event confirmation is claimed. A3.4 remains open.


## 2026-12-03 — A3.4.0 Intel candidate census qualified

- Exact pinned discovery source: Intel microcode data repository commit `d71fe4e2f0f70a49ebbac7f2c7e915f181361974`, releasenote.md blob `7b6882a7c0abb5540863657d80704cdeb680edd6`, 157,503 bytes.
- Census: 43 release sections; 35 unique numeric Specification Update IDs; 3 seed docs already byte-pinned; 32 linked documents still unpinned; 11 legacy URLs; 1 unlinked title-only Core Series 2 P-core reference. This source is not an exhaustive EDC catalog.
- Exact-head Windows qualification on ca1bdfc9650a9c5e052253074e022a4bfb06f7c7: run 47076622858/job 144149440717 SUCCESS. R2.6 170/170, R2.7.1–R2.7.9 151/151, encoding 5/5, repository 83/83, Stage 7A 23/23, evidence binding 101 files.
- Artifact 15704710855; ZIP SHA-256 `e021f9fa5a6c3d7548f1fff89f867a7f94726c1686d3538114f10ea85c4b741f`; embedded JSON SHA-256 `19f353724d9e105060af5f78713a3e7c431c67e097cfe7eb6df24f277ecfa5c5`; both independently recomputed and embedded HEAD/tree match.
- Failed attempts 47075965076 and 47076175541 are retained; the first had one stale A3.3 status assertion; the second had the evidence-writer suite-key mismatch. Both were fixed and final 151/151 PASS.
- Next: A3.4.1 byte-pin 32 remaining docs; A3.4.2 reconcile legacy/unlinked references; A3.4.3 compare with official Intel EDC catalog; A3.4.4 complete item inventory; A3.4.5 full errata impact adjudication; A3.4.6 Intel evidence closure. A4 AMD source/terms disposition and E.3.6.4-ABI remain parallel.
- No owner approval, signature, personal commitment or identity disclosure is required or claimed. No SKU chosen, no vector or frozen corpus, no native decoder/ABI/physical-read qualification.


## 2026-12-03 — A3.4.1 per-document Intel Specification Update evidence ledger

- Exact source workflow run 47084755208/job 144177705281 SUCCESS; 34/34 Windows PowerShell 5.1 source-manifest regressions; every one of the 46 committed documents has a manifest row; first and independent retrieval completed.
- Inventory status is PARTIAL, not PASS: 26/46 byte-pinned and independently re-fetched; 20/46 BLOCKED_HTTP_403. Within the 35 numeric Specification Update candidates, 15/35 are byte-pinned (3 A3.1 seeds + 12 newly acquired), 20/35 remain blocked.
- Source artifact 15708032049, ZIP SHA `a9617b9e450630c0a56d67bd45dc118192df51171913e1be89bae643bbb1ed9c`; manifest JSON SHA `468d74423760f03cf0875a2dfa99f276d7e87a9e7635541d9b71f17c7b38a697`; independent verification JSON SHA `c278e0bc64b4a75fff057c741069b7b1456a32270b6906fe5622194f83fa4784`. No raw PDFs persisted/uploaded.
- Candidate 631123 is officially marked Intel Confidential; no access-control bypass. HTTP 403 on other candidates does not establish confidential classification.
- Stage7A exact code-head push run 47084754907/job 144177703026 SUCCESS: R2.6 170/170; R2.7 151/151; encoding 5/5; repo 83/83; Stage7A 23/23; evidence bindings 101. Artifact 15707757804; ZIP SHA `0379d0cfa2b6b61c04d5b5137a497fc094115c8d9b69ffacf07d3a9736ada43f`; embedded JSON SHA `a177c7ce2f55443c44e728fde57498dd7359ef79c1aefcd7ab16deb221d3e74a`. No same-head pull_request event claim.
- Next: A3.4.1-B exact cover/revision inspection for 12 new byte pins; A3.4.1-C permitted official access route resolution/typed blockers for remaining 20; A3.4.2 legacy URL and P-core reference reconciliation; A3.4.3 Intel EDC catalog coverage; A3.4.4 full document item inventory; A3.4.5 current-revision impact adjudication; A3.4.6 closure. A4 AMD source-use disposition and E.3.6.4-ABI in parallel.
- No owner approval, vector derivation, SKU choice or corpus freeze is claimed. PR #128 and #130 remain open/draft/unmerged.


## Final A3.4.1 report-bearing exact-head qualification — 2026-12-03

- Exact report/register-bearing HEAD `928812c0f295252b761d139be7ba16a194071d64` / tree `c3d941a6141d46133a7fc33456862d3d7a3cd8fc`; Windows Stage 7A push run 47086337893/job 144183296595 SUCCESS.
- R2.6 170/170; R2.7.1–R2.7.9 153/153; encoding 5/5; repository 84/84 UTF-8/no-BOM; Stage 7A 23/23; evidence binding 102 files.
- Artifact 15709681055; ZIP SHA-256 `ebc38ebcdb8b164fc7aaa129848be9d036de96cc913f059fb12240003801dff2`; embedded JSON SHA-256 `506ab4362d8a19531c03f93f6afea2cecc6db09d0b5bd907c773d14ab0ada2ad`. Hashes independently recomputed; embedded status/head/tree match.
- This is push-run only; no same-head pull_request event qualification is claimed.
- Intel source universe remains PARTIAL: 26/46 pinned; 20/46 blocked. No vectors or corpus. Owner approval not required or claimed.
- Next: A3.4.1-B and C; A3.4.2; A3.4.3; A3.4.4; A3.4.5; A3.4.6. A4 AMD and E.3.6.4-ABI in parallel. PR #128/#130 remain open/draft/unmerged.


## 2026-12-03 — Governance and source-route audit update

- R3 evidence-only technical adjudication supersedes the prior owner-disposition blocker. No personal promise, owner signature, identity disclosure or financial commitment is a technical qualification prerequisite.
- The branch A3.4.1-C route workflow and Stage 7A workflow completed successfully on `d9e63fee5750f4cc25394a831423c03c0e634eb1`. Route discovery result is partial; see B4.
- A3.4.1-D downloader/reconciler/tests/workflow have been generated. Their exact-head qualification is pending and must not be reported as pass until Windows Actions evidence is inspected.
- Preserve the 83-case baseline/ABI/DevAgent blockers and all historical run records; this session does not resolve them.


## 2026-12-03 — A3.4.1-D completion update

- A3.4.1-D passed on exact head `5f6c5612d0b097d7ee775ef0558413870cbe2597` in run `47113954401` / job `144279790103`: 24/24 tests; exact prior artifact identity and source ledger reconciliation; report artifact `15722398361`.
- Same-head Stage 7A run `47113954515` passed R2.6 170, R2.7.1–R2.7.10 158, Stage 7A 23/23, evidence binding 109 tracked inputs.
- The canonical source register has not been changed. Four route PDFs are provisional and are not added to the source pin denominator until cover/revision and errata impact review.
- Next target is A3.4.2 legacy URL/title-only reference reconciliation. Preserve AMD source-use blocker, corpus-not-frozen status, native ABI/decoder/physical-read blockers, M1–M6 baseline provenance issue and historical ABI audit.


## B5 — A3.4.2-B legacy Intel PDF byte acquisition (2026-12-03)

- Five explicit candidate document URLs are listed in the A3.4.2-B candidate manifest: 714071, 334663, 730694, 332317 and 338014.
- The pipeline uses independent HttpClient/HttpWebRequest retrieval, a closed Intel HTTPS host allowlist, per-redirect host validation, PDF framing checks, 20 MiB memory cap, exact byte/hash equality and metadata-only artifact output.
- Source-use permission, current revision, errata applicability and processor scope remain separate gates. The new eligibility predicate rejects a byte pin unless all are explicitly adjudicated.
- The first workflow attempts revealed and repaired the malformed Windows artifact upload path. The redirect-evidence mutation test's expected source-head pin was corrected.
- **Status: IMPLEMENTATION PRESENT; FINAL CURRENT-HEAD QUALIFICATION PENDING.** Do not mark byte-pin success from workflow completion alone; inspect all five result rows, exact run/head binding and metadata artifact. HTTP 403 remains a blocker; do not bypass it.
- Canonical Intel source counts remain unchanged. No new hashes have been promoted to the canonical source register.


## B5 — A3.4.2-B qualification and A3.4.2-C alias correction (2026-12-03)

- A3.4.2-B exact-head run 47121751956 on `628ca48c1f2e2eff5c15579f11810b91ca6993e4` completed SUCCESS. The candidate/PDF guard suite passed 34/34. The metadata artifact records 5 candidates, 0 byte pins, 5 paired HTTP 403 blockers. Artifact ID 15730456580; ZIP size 1,899 bytes; SHA-256 `bc175e99e87d0813e1881887b588e7847a5d9ecf25e2315b5703c6841b93c85e`.
- Do not call the five source documents pinned. The workflow result is tooling qualification plus authoritative per-candidate access failure evidence. All source-use/currentness/errata/applicability fields remain unadjudicated.
- A3.4.2-C corrects 615213 as a historical Intel delivery/content identifier for document 341079, supported by Intel's current EDC 341079/version 023 public record and its legacy content-details download target. This reduces the crosswalk's distinct publication count from 12 to 11 and the remaining new-pin/revision workload from 10 to 9. The canonical register and source-pin counts are unchanged.
- The B workflow's native-process LASTEXITCODE use after PowerShell scripts and a missing content-type field in the synthetic successful-pin test are being corrected so the 18 adversarial evidence-manifest tests actually run and appear in logs.
- The Core Series 2 P-core reference and the independent Xeon E5 candidate remain open; Intel catalog completeness and errata applicability remain open.


## B5 — Current source/decoder gate update (2026-12-03)

- A3.4.2-C exact Windows pass: run 47129388790, commit 71cd0813796e030e08f6c7bdfca800d4a1782ced, 32/32. Current 10th Gen publication is 341079 version 023 (2026-04-01); 615213 is treated as a legacy content-delivery ID for revision 013, not a second current publication. The PDF bytes and old marketing URL redirect remain unpinned/unobserved.
- A3.4.2-B exact Windows pass: run 47129470794, commit 1ca2eef7f984411daa691c2483e63a9c3eb9a46b. Candidate guards 34/34; evidence-manifest mutation tests 18/18; evidence validator PASS; artifact 15735001889 uploaded and independently inspected. The five public Intel PDFs remain 0/5 byte-pinned because both transports returned HTTP 403 for all five. Preserve 5/5 blocked, do not bypass.
- Same-head Stage 7A run 47129470604 passed R2.6 170, R2.7.1–R2.7.10 158, 7A 23/23 and run-bound evidence for 114 tracked files.
- AMD APM revisions previously recorded are not current enough for A4 finalization. Discovery now identifies Vol1 24592 Rev3.25 (May 2026), Vol2 24593 Rev3.46 (Oct 2026), Vol3 24594 Rev3.39 (Oct 2026), Vol4 26568 Rev3.27 (July 2026), Vol5 26569 Rev3.16 (Nov 2021). A4 requires official-byte pins and revision-history comparison for this set before corpus use.
- A3.4.2-D Core Series 2 with P-cores remains no-public-Specification-Update-ID/source-URL DEFERRED. Do not substitute 834774 (Core Ultra Series 2) or 615781 (performance index).
- Full Reverse Engineering remains NOT COMPLETE: immutable source-derived corpus, AMD source adjudication, native pointer ABI, Decoder A/B, PE read-only analysis integration and physical-read proof remain open.


## B6 — AMD A4 exact-byte evidence (2026-12-03)

- A4 run `47133167649` on exact head `142a8c4b20ec268ce50835022c5fe3ede9b9bd89` passed **31/31** revision/PDF tests and **15/15** evidence-manifest tests, completed both official source acquisitions, validated the exact head/run and uploaded metadata-only evidence.
- AMD APM Vol2 publication 24593 Rev3.46 (2026-10-28): 15,813,681 bytes, SHA-256 `e4130d5aa26227b6a116d75af9e0f6e5adb4c034ff0d49a3c0fe73c3f49794cf`.
- AMD APM Vol3 publication 24594 Rev3.39 (2026-10-28): 16,226,519 bytes, SHA-256 `b598514b19f204d973040d9867a7ffc48c949009a8b3dc86b20c9188e721ee45`.
- Both documents independently retrieved by HttpClient and HttpWebRequest, HTTP 200/200, equal lengths and SHA-256. Artifact 15739715735, 1,512-byte ZIP, SHA-256 `730c9623f5ff80ee9cfab72984b0b384ec30808a32cf13d0edfa66f60bedd3d1`; internal JSON 6,113 bytes, SHA-256 `09ac9995a66e0576a82d53beb5928253c3626747ce548aabcb0f058610fdbe48`.
- Source-use permission and corpus eligibility remain unadjudicated. No raw manual bytes were uploaded or stored. A4 overall is PARTIAL: Vol1 3.25 and Vol4 3.27 lack official page confirmation; Vol5 3.16 is NDA-restricted.
- Same-head Stage 7A run `47133167397`: R2.6 170; R2.7.1–R2.7.10 158; Stage7A 23/23; evidence binding 116 tracked files.
- Next source gates: A3.4.3 authoritative Intel EDC catalog completeness; A3.4.4–A3.4.6 Intel errata/change/applicability closure; A4 remaining AMD source revisions and terms. Corpus and native Decoder A/B remain blocked.


## 2026-12-03 — Exact-head Reverse Engineering status update

### A3.4.4 — targeted Intel errata expansion qualified (not full errata closure)

- Exact-head run `47156490622`, commit `0abe9f36105b360334613ce0add3ad1842582b72`, job `144431816824`: **60/60 PASS**.
- Full Rev017US summary table: 103 rows, 102 active, GNR28 Removed. Fifteen selected detailed items have HTML anchors and explicit decoder-impact classifications: GNR11, GNR20, GNR61, GNR62, GNR70, GNR71, GNR76, GNR77, GNR78, GNR83, GNR90, GNR96, GNR99, GNR102 and GNR103.
- **87 active item details remain unadjudicated.** 835486 PDF byte identity, exact affected-stepping table mapping and source-use decision remain open. No normative vectors or corpus eligibility were promoted. Keep the broad Intel errata scope blocker open.

### E.3.6.3-B and C — contract gates qualified

- B vector contract: 35/35 on exact head `20d99f3a58e2fc0b0e03656f825ea8694b1f6b84` (run 47153802338). Schema/verifier correctness only; zero vectors created.
- C derivation/corpus release gate: 13/13 on exact head `09eb1974d8423155544c3ced5ad3fa83d2728775` (run 47154910788). Synthetic packages cannot be corpus-eligible; normative candidates require two distinct derivations, source anchors, cleared source-use/current revision/errata/applicability/conflict state and independent review. Corpus remains empty and NOT_FROZEN.

### Source and native execution blockers retained

- A3.4.2-B run 47129470794 succeeded as an acquisition tool, not as source coverage: five Intel PDF candidates were all paired HTTP 403; 0/5 pins. Metadata-only artifact 15735001889, 1,896 bytes, SHA-256 `270a0ebe9d3361c5e76735cb89a6b9ad74bde72f886ede27f23d0c33ae456a7a`. Do not bypass.
- A3.4.3 metadata reconciliation passed 45/45, but catalogue completeness remains PARTIAL (12 public EDC metadata records captured; 20 candidate IDs blocked; 631123 confidential).
- A3.4.2-C corrects 615213 alias relation to 341079; A3.4.2-D explicitly defers the Core Series 2 P-core identity with no document ID/PDF/revision/hash.
- A4 exact-byte acquisition: AMD Vol2/Vol3 are pinned (24593 Rev3.46 and 24594 Rev3.39); source-use permission NOT_ADJUDICATED. Vol1/Vol4 newer revision claims remain secondary-only; Vol5 NDA-restricted.
- Native Decoder A/B have not started. Full external ABI, unwind/stack arguments and physical-read guard-page/watchpoint qualification remain open. The reverse-engineering system is not yet complete.

### Current exact-head regression

Same-head Stage 7A run 47156490639 / job 144431816846 passed R2.6 170; R2.7.1–R2.7.10 158; Stage 7A 23/23; UTF-8 checks 132 files; R2.7.10 evidence binding 120 tracked files. Artifact 15751946168 (11,866 bytes; SHA-256 `8fcd03f32704dce8a32d25a037aeb3f274bb309d57c4f6719dc3d3490d674fd2`).

PR #128 remains OPEN / DRAFT / UNMERGED; no merge, default-branch promotion or owner-acceptance event is claimed.


## 2026-12-03 — A3.4.6-A / A3.4.4-D source and errata closure update

- A3.4.6-A Windows source-use/normative-scope gate passed 20/20 on commit `5c37b8235c9c6fd2920442de8b014782cb13fc02`, run 47166694924/job 144468625874. The ten Intel SDM revision-093 exact-byte identities were cross-checked against the canonical source register; AMD A4 Volumes 2/3 identities were checked against their metadata-only acquisition proof. Source-use clearance remains DEFERRED; no legal opinion or owner approval is claimed.
- Same-head Stage 7A run 47166694946/job 144468625355 passed R2.6 170, R2.7.1–R2.7.10 158, Stage 7A 23/23, UTF-8 validation for 135 files and evidence binding for 122 source/evidence inputs. Evidence artifact 15754239829, 12,040 bytes, SHA-256 `6268d2a42aa70cedfe07a90358e52414cf3bb90fe644bb3a4fac93a5c9403bd7`.
- A3.4.4-D triaged all 103 summary rows, preserving one Removed row and leaving 83 active title-only rows DEFERRED. Nineteen instruction/feature-adjacent candidates have official HTML detail spans screened; none changes the generic decoder oracle. Test 108/108 on run 47165267303.
- Intel 835486-017US remains not PDF-byte-pinned; B-Step errata status applies to the component stepping scope documented in the current table. UCC/XCC physical B versus HCC physical H remains a strict distinction. HCC applicability is not inferred from CPUID 0xA06D1.
- Corpus is still zero-entry / NOT_FROZEN. Decoder A/B absent. The internal Win64 string pointer/length ABI does not establish an exported native API. DPRB has not been executed.
- Next: A3.4.5 physical stepping/applicability; A3.4.6-B source-use disposition; then a native exported ABI milestone; source-qualified vector derivation; Decoder A/B and DPRB.
- PR #128 remains OPEN / DRAFT / UNMERGED. No owner-attestation, signature, OWNER_ACCEPTED event, merge or default-branch promotion.


## B6 - A3.4.6-B source-use activity enforcement (2026-12-03)

- Intel and AMD source acquisition workflows are being converted to static-validation-only. They will not invoke network acquisition scripts or upload acquired-source artifacts.
- Intel and AMD acquisition scripts hard-stop before module/network initialization. Historical byte hashes are preserved as identity evidence only; no new source acquisition occurs.
- Intel Terms of Use clauses 4.1.14, 4.1.16 and 4.1.17 address automated searching/scripts, data mining/metadata harvesting and systematic downloads. Clauses 6.4 and 8.1 address other content/document uses. The SDM-specific software-implementation statement's interaction with those terms for public/commercial distribution remains unresolved.
- AMD APM 40332 Rev4.09 page 2 prohibits reverse engineering/disassembly and provides no IP license. AMD APM-derived RE is excluded pending independently established permission or new authoritative terms.
- A3.4.6-B policy and static tests are added. Exact-head Windows qualification is pending. This does not close Intel EDC catalog/errata gaps, the Intel 835486 PDF/stepping gap, source-use public distribution, corpus, ABI, decoders or DPRB.
- No owner approval, personal attestation, identity disclosure, signature or financial commitment is required or invented.


## B6 resolution - A3.4.6-B source-activity control qualified (2026-12-03)

A3.4.6-B is QUALIFIED on exact head 6e53c1e9e7458c1d3aca788132ca9c8c329e0bc1:
- Intel workflow 47173761995: 34/34 + 18/18 + 26/26 PASS.
- Source-use workflow 47173762043: 26/26 + 3/3 + prior A3.4.6-A 20/20 PASS.
- AMD static workflow 47173761978: 42/42 + 15/15 + 26/26 PASS.
- All workflows SUCCESS; no Intel/AMD requests or new source artifacts were produced.
- A real test defect was fixed: the static rule now rejects an acquisition-script invocation rather than mere mention of its filename. First failed runs remain preserved.
- Intel and AMD acquisition scripts hard-stop before HTTP/module initialization; corresponding workflows are static-only.
- The issue is resolved as a source-automation safety defect. Vendor source-use/derived-corpus permission, Intel catalog/errata, AMD scope, corpus, native ABI, Decoder A/B and physical-read qualification remain separate open issues.


## E.3.6.4-ABI internal Win64 scope - qualified (2026-12-03)

- Run 47174605094 / job 144496906070 passed 11/11 on exact head 4b7dbc804d344be044d99a7ea471489736647839.
- Actual Sharnou-generated PE: 6,144 bytes, SHA-256 10fea9a934e2fe148a08d3dd11eee2ee51a72987bc708067ce3323368832706e. SharnouPEVerify passed; runtime output was 3/1/0/8/12/15.
- Metadata artifact 15761025374: 1,443 bytes, ZIP SHA-256 cb444f80e9af50594d0115527599f73995f1adbc5a8e9fd8076a4dd8f863bbff.
- Qualified only for internal Win64 four-GP-slot string pointer/length pairs, the RCX/RDX, RDX/R8 and R8/R9 placements, 64-bit dereference, type/slot diagnostics, and 32-byte home-space reservation.
- External exported C ABI, stack args, varargs, FP/vector calling convention, exceptions/unwind, Decoder A/B ABI and physical-read boundary remain open.


## E.3.6.4-ABI internal Win64 qualification - PASS within declared scope

Exact run 47174605094 / job 144496906070 on code head 4b7dbc804d344be044d99a7ea471489736647839 passed 11/11. Sharnou-generated PE: 6,144 bytes, SHA-256 10fea9a934e2fe148a08d3dd11eee2ee51a72987bc708067ce3323368832706e. SharnouPEVerify and runtime passed; output 3/1/0/8/12/15. Metadata artifact 15761025374 (1,443 bytes; SHA-256 cb444f80e9af50594d0115527599f73995f1adbc5a8e9fd8076a4dd8f863bbff).

Same-head Stage 7A run 47174604981 passed R2.6 170, R2.7.1-R2.7.10 158, Stage 7A 23/23 and evidence binding 124 inputs. Artifact 15759726815 (12,205 bytes; SHA-256 9a0ddaab2e13eaf7c09ae7318831e034dd30270b49490969d07ab454b2fa0807).

Qualified scope is internal Win64 string pointer/length pairs in RCX/RDX, RDX/R8 and R8/R9, pointer dereference, typed parameter checks, four GP slots and 32-byte shadow/home space. External C ABI, stack parameters, varargs, FP/vector calling convention, exception/unwind, native decoder and physical-read qualification remain open.


## Current-head regression snapshot - 2026-12-03

- Current head `c826cb78c0521ed248ee8e5e866ec6f0f0b5886d`: Stage 7A run `47175142303` SUCCESS; R2.6 170, R2.7.1-R2.7.10 158, Stage 7A 23/23, evidence binding 124 inputs. Artifact `15759902079`.
- Internal Win64 String ABI repeat `47174929945` SUCCESS, 11/11, on `4126345c6bcce8c2078733208aa24875e540a25d`; compiler/verifier/test source identities match the earlier ABI-tested commit. Artifact `15758244976`.
- A3.4.6-B exact-head source-use controls and static Intel/AMD workflows passed on their tested code/test head. No vendor requests were made and no source-acquisition artifacts were generated.
- Remaining system blockers unchanged: public Intel use/corpus scope, Intel EDC catalog/errata/product applicability, AMD APM scope exclusion, zero-vector corpus, Decoder A/B absence, DPRB not run, and the wider exported/stack/varargs/FP/vector/unwind ABI.


## Latest exact-head Stage 7A requalification - 2026-12-03

Run `47175817713` on `6c8a717c7e80868a472e01f4e0790e0ff2e39ac1`: SUCCESS. R2.6 170; R2.7.1-R2.7.10 158; Stage 7A 23/23; UTF-8/no-BOM scan 139 files; evidence binding 124 tracked inputs. Artifact `15760203308`, 12,201 bytes, SHA-256 `3b43c490d7c5cc1f8265329a5263b5a92b91db644a0119aaa1b89a99bf68c606`.

This keeps the existing compiler regression gate green. It does not qualify any native decoder or physical-read boundary. Full RE remains incomplete because the normative corpus is zero-entry/not frozen, Intel source-use and catalog/errata gaps remain, AMD APM-derived RE is excluded, Decoder A/B are absent, and DPRB is not run.


## 2026-12-03 - Latest exact-head qualification and E.3.6.4-EXPORTED gate

- Stage 7A run `47176175099` / job `144502523471` is SUCCESS on exact head `823b6b5efa8b9f65f556dadeda4951e9f0b99a79`: R2.6 170/170; R2.7.1-R2.7.10 158/158; Stage 7A 23/23; UTF-8/no-BOM 139/139; R2.7.10 evidence binding 124 tracked inputs. Artifact `15761780692`, 12,205 bytes, SHA-256 `252c2124f5328cccb1eea5f685ea24d1d57adecf812bcb359d3f66a2019c1b34`.
- New design file: `Docs/H4.0-E.3.6.4-EXPORTED-Native-Decoder-ABI-and-DLL-Qualification.md`. It specifies a synthetic-only, externally callable ABI/DLL qualification track. Status is SPECIFICATION / NOT IMPLEMENTED.
- Verified current boundary: compiler/linker and PE verifier currently qualify an executable image only; no export table, DLL profile, or exported decoder ABI exists. Existing internal string ABI success must not be promoted to exported ABI success.
- Required implementation: DLL writer and export table; separate strict PE verifier DLL profile; explicit export declaration; four-slot pointer/length input/output ABI; checked byte-span primitives; PowerShell 5.1 real host invocation; hostile export-table tests; exact-head evidence.
- No secondary compiler, assembler, linker, MSVC/Clang/Visual Studio/MSBuild/CMake, downloaded toolchain, package install, or external source artifact acquisition is permitted.
- Normative source/use remains independently unresolved: Intel public/commercial distribution and derived-corpus use is NOT_ADJUDICATED; AMD APM-derived reverse engineering remains EXCLUDED pending authoritative permission/new controlling terms; acquisition remains static-only. No permission is inferred.
- Corpus 0 / NOT_FROZEN; Decoder A/B NOT IMPLEMENTED; DPRB physical-read proof NOT RUN. The new ABI work cannot be counted as decoder or DPRB qualification.
- PR #128 remains OPEN / DRAFT / UNMERGED. No default-branch update, merge, PE-verifier promotion, or RE-5 execution.


## 2026-12-03 — E.3.6.4-EXPORTED-1 resolved / qualified

The EXE-only writer/verifier gap has been closed for the bounded PE32+ DLL profile on exact tested head `bc2c7d8391b9c471c86ed210f3ba8a9b625cfeba`.

- Stage 7A run 47185628480 / job 144536675005: SUCCESS; R2.6 170/170; R2.7.1–R2.7.10 158/158; Stage 7A 23/23; UTF-8/no-BOM 142/142; R2.7.10 evidence binding 124 inputs.
- DLL run 47185628492 / job 144536793002: SUCCESS; PE32+ DLL/export adversarial suite 26/26; internal String ABI 11/11; EXE control + Stage 7A 23/23.
- Real Sharnou DLL: 4,096 bytes; SHA-256 `8b7cddc6c301cd8cdc0546d52b6a2b1b117657e753b568bb54ac09a0f48759d0`; two deterministic exports; strict DLL verifier accepted it.
- EXE compatibility remains qualified by an EXE control build/run and the full 23/23 Stage 7A suite.
- DLL artifact 15765194973: 2,588 bytes; SHA-256 `d47b5fba773809f91df4341f3efe1d469ecabd6810f72f69b9af649ce67b43ca`.
- Stage 7A binding artifact 15764617453: 12,199 bytes; SHA-256 `38f1728cf7e50f419fae897acba78b0e52fa7f757b7c85712f89f45577aa973f`.

Prequalification failures were preserved: two runs exposed the PowerShell interpolation defect `$outputLabel:`; a later 25/26 DLL run exposed a malformed UInt32 overflow poison constant in the adversarial test fixture. Both were corrected before final exact-head passes.

**Issue resolution boundary:** E.3.6.4-EXPORTED-1 is QUALIFIED. This does not prove LoadLibrary/GetProcAddress host invocation or full exported function ABI use; it does not add safe span intrinsics, Decoder A/B, instruction semantics, normative vectors, corpus freeze, or DPRB physical-read PASS.

Next: host invocation through built-in PowerShell/.NET interop without Add-Type or a secondary compiler; then complete typed span ABI and checked input/output primitives. Keep all decoder semantics blocked until normative source-use and corpus requirements are satisfied. Overall RE remains INCOMPLETE; PR #128 remains OPEN / DRAFT / UNMERGED.


## 2026-12-03 — E.3.6.4-EXPORTED-1 through EXPORTED-5 qualified (bounded scope)

The native PE32+ DLL writer/export verifier, explicit source export declarations, bounded byte-span helpers, real Windows host invocation and exact-head evidence gates are now qualified on exact tested HEAD `510517dc642d4d78f6050ca4d5c613a0019e87f3`.

### Exact-head Windows evidence

- Stage 7A/cross-artifact run [47189309644](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47189309644), job 144550042583: SUCCESS. R2.6 170/170; R2.7.1–R2.7.10 158/158; Stage 7A 23/23; UTF-8/no-BOM 143/143; R2.7.10 evidence binding 124 tracked inputs. Artifact 15765648084, 12,195 bytes; SHA-256 `7f6fa5250acfb3f26baaa5006cb95547bc69dd59f67d951f67fcb5b6acfe1ed9`.
- DLL/host run [47189309041](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47189309041), job 144550058079: SUCCESS on the same HEAD. DLL writer/verifier/adversarial suite 26/26; PowerShell host/span/guard-page suite 33/33; internal String ABI 11/11; EXE control PASS/output 17; Stage 7A 23/23.
- Generated Sharnou DLL: 7,168 bytes; SHA-256 `0455aaa4d42f8497c84fb52d1bf6b0ce972e14e7ccd66811b35090ad429f4bbf`; 13 named exports.
- DLL artifact 15765637997, 4,390 bytes; SHA-256 `a4c87e988066ad3cff2cde0ca614a9a100a1259e3fb711bdba2ca9661283175e`.

### Technical disposition

- Explicit exports are restricted to two typed String pointer/length pairs and integer return; host calls prove 64-bit pointers above 4 GiB, exact length marshalling, actual pointer dereference, LoadLibraryW/GetProcAddress, repeated calls and eight-way concurrent bounded-span reads.
- `sh_span_read_u8` enforces pointer validity, address arithmetic, caller length, and the 15-byte architectural read ceiling before dereference; returns byte 0–255 or -1.
- `sh_span_write_u8` enforces pointer validity, address arithmetic, output capacity, and byte range before the one-byte store; returns 1 or -1.
- Real Windows PAGE_NOACCESS tests used a two-page VirtualAlloc region. They verified the final accessible byte and that offset 15 / exact caller-request-end reads and writes reject before accessing the protected page.
- Default EXE output remains the default and was separately compiled, PE-verified and executed; Stage 7A remains 23/23.

### Boundary and unresolved system blockers

This completes EXPORTED-1 through EXPORTED-5 only for the synthetic DLL/export/span fixture. It does not implement a decoder, validate instruction semantics, or qualify the DPRB hardware-watchpoint protocol against actual Decoder A/B exports. Exception/unwind interop, stack args, varargs, FP/vector ABI and a generic arbitrary-memory API are outside the qualified contract.

Intel public/commercial source-use and derived-corpus distribution remain NOT_ADJUDICATED; Intel catalog/currentness/errata/applicability remain PARTIAL; AMD APM-derived RE remains EXCLUDED pending authoritative permission/new controlling terms. Automated source acquisition remains disabled. Corpus is 0/NOT_FROZEN; Decoder A/B NOT IMPLEMENTED; DPRB against actual decoders NOT RUN; final differential and PE-analysis integration NOT COMPLETE.

**Overall Reverse Engineering remains INCOMPLETE.** PR #128 remains OPEN / DRAFT / UNMERGED. No owner declaration, personal signature or approval has been required or fabricated.


## 2026-12-03 — Current exact-head EXPORTED qualification and source-coverage reconciliation

- PR #128 branch `audit/h4-e36-2-decoder-contract`, exact HEAD `54d8641a68bf59c6fe583a8a54592aea63b76096`, remains OPEN / DRAFT / UNMERGED.
- Stage 7A/cross-artifact run `47190008754` / job `144552574178`: SUCCESS; R2.6 170/170; R2.7.1-R2.7.10 158/158; Stage 7A 23/23; UTF-8/no-BOM 143/143; evidence binding 124 tracked inputs.
- DLL/host run `47190008723` / job `144552574476`: SUCCESS; DLL/export profile 26/26; host/span/PAGE_NOACCESS 33/33; internal String ABI 11/11; EXE control PASS/output `17`; Stage 7A 23/23. Generated DLL 7,168 bytes, SHA-256 `0455aaa4d42f8497c84fb52d1bf6b0ce972e14e7ccd66811b35090ad429f4bbf`, 13 synthetic exports. These results qualify E.3.6.4-EXPORTED-1..5 only.
- A3.4.4 count reconciliation: 835486-017US has 103 summary rows (102 active), 25 targeted public-HTML detail records, and 77 active rows remaining without targeted detail screening. The 19 title-triggered subset and 83 titles with no obvious decode cue are independent title-screen categories; six further rows were separately selected for detail screening. Do not report 83 as the remaining unscreened-detail total.
- Source/decoder blockers are unchanged: Intel EDC catalog completeness PARTIAL (35 candidate IDs, 15 pinned, 20 blocked; full collection export/pagination not proven); 835486 PDF not byte-pinned; HCC H-step applicability unresolved; Intel source-use/derived-corpus distribution NOT_ADJUDICATED; AMD APM-derived RE EXCLUDED; corpus 0/NOT_FROZEN; Decoder A/B NOT IMPLEMENTED; DPRB actual-export tests NOT RUN; final differential and PE-analysis integration NOT COMPLETE. Vendor acquisition remains hard-disabled.
- The qualified generic span/PAGE_NOACCESS tests are not DPRB-PROTOCOL-2. The EXE profile remains default and its control still builds, verifies and runs with output `17`. No owner approval/attestation has been invented or required.


## 2026-12-03 — E.3.6.5–E.3.6.11 milestone planning and hard source-use boundary

- Added `Docs/H4.0-E.3.6.5-to-E.3.6.11-Next-Milestones.md` defining source eligibility, catalog/applicability closure, corpus freeze, independent Decoder A/B, DPRB-PROTOCOL-2, and final integration gates.
- Source rights are not a technical defect that can be repaired by changing code. Official Intel website terms currently state restrictions on automated searches/scraping, text/data mining, systematic downloading/collection, and document copying/distribution/derivative works absent express written permission, while §8.1 provides only a limited informational/non-commercial personal-use permission unless otherwise authorized. This is a scope risk requiring qualified legal/contract review, not a legal conclusion by this engineering record.
- New issue tracks the required evidence-backed source eligibility decision. Until resolved, keep vendor-source acquisition hard-disabled and do not create Intel-derived normative vectors or a distributed corpus.
- AMD APM-derived RE remains excluded. No owner declaration, signature or approval has been fabricated.
- Status remains: synthetic DLL/span track QUALIFIED; corpus 0/NOT_FROZEN; Decoder A/B NOT IMPLEMENTED; DPRB actual exports NOT RUN; final integration NOT COMPLETE; overall Reverse Engineering INCOMPLETE.


### E.3.6.5 — Normative-source eligibility (Issue #133)

- Status: OPEN / BLOCKED / NOT ADJUDICATED.
- Scope: source-specific rights and permitted activities for human review, retention, automated retrieval, text mining, derivation, CI processing, publication and redistribution.
- Exit: express permission/license for the exact scope with independent qualified review, or explicit exclusion and a licensed alternative/narrowed ISA scope. Public availability and hashes do not imply permission.
- Vendor acquisition remains hard-disabled; AMD APM-derived RE remains excluded.


### E.3.6.5.1 — Alternative oracle candidate audit (Issue #134)

- E.3.6.5.1-A candidate discovery/classification: COMPLETE.
- ISA Database x86: LIMITED curated-reference lead; raw release/license/NOTICE and third-party field scope not pinned.
- x86-64.net: LIMITED corroborative lead; split licensing declared; exact insn.json/notice hashes missing; AMD PPR-derived CPU metadata excluded.
- BinPrey x86 vectors: LIMITED hardware-observation dataset; per-file Parquet digests, dataset-to-generator revision mapping and contributor rights chain incomplete; never normative.
- Intel XED: LIMITED corroborative reference only; pinned commit does not become a Sharnou build/runtime dependency.
- Normative corpus allowlist remains empty. Vendor-source acquisition remains disabled. Intel SDM derived corpus remains excluded pending a separate decision; AMD APM-derived reverse engineering remains excluded.
- Next submilestone E.3.6.5.1-B: exact immutable dataset/file/license/NOTICE pinning and provenance closure. Issue #134 remains OPEN pending remaining acceptance.
- Dedicated Windows fail-closed eligibility gate: run 47200876094 SUCCESS on commit 699726c4ab866e24b01b37a68ccbaa1b10737753. Stage 7A run 47200875805 was not yet completed at time of note.


### E.3.6.5.1 — Exact-head Windows qualification (2026-12-03)

- Implementation/test head `b4436b2a2687ccd1150e195483617d0f9bbb8ef7` passed dedicated eligibility run [47201176715](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47201176715), job 144592920210: 14/14 adversarial tests; six-source audit validated; zero normative allowlist entries.
- Same exact head passed compiler/cross-artifact run [47201176737](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47201176737), job 144592921477: 149-file UTF-8 scan, R2.6 170, R2.7.1–R2.7.10 158, Stage 7A 23/23, evidence binding 124 inputs.
- Artifact 15771188338: 12,204 bytes, SHA-256 `03822bedf2d386737765c8f2bf33ab0d95e19877c4bb342363eff5915cdf124b`.
- Scope remains bounded: source rights and candidate semantic correctness not qualified; no candidate data downloaded/ingested; corpus 0/NOT_FROZEN; decoder A/B not implemented; DPRB not run. Issue #134 stays open; Issue #135 tracks E.3.6.5.1-B.


### E.3.6.5.1-B — Partial upstream license digest pinning (2026-12-03)

- E.3.6.5.1-B.0 is COMPLETE only for upstream repository LICENSE files:
  - XED 0bcb6237345c5066726dcc08b3d87928df3b5b26: LICENSE 10,027 bytes, SHA-256 7330526e510d83ee5da23f9653b67024fefab6d0a56bfa76dfdf2497aef647c6.
  - LLVM 85ac560262434c9ccfc0c183ec22d4138ed647fb: LICENSE.TXT 15,141 bytes, SHA-256 8d85c1057d742e597985c7d4e6320b015a9139385cff4cbae06ffc0ebe89afee.
  - Clang same commit: clang/LICENSE.TXT 15,140 bytes, SHA-256 ebcd9bbf783a73d05c53ba4d586b8d5813dcdf3bbec50265860ccc885e606f47.
  - x86Tester 684fc1f9d6e9d5c211267024193f8f6b63b0a157: LICENSE 1,064 bytes, SHA-256 71096769a522aff286c5da52fcb6da12b0c6d1c4ffeae5ed02111b6825ac49cc.
- ISA Database snapshot manifest (2026-11-25) reports 6,691 records, 957 x86 records, 927 mnemonics. Its publisher x86.json digest remains not independently verified; LICENSE/NOTICE/manifest raw hashes missing.
- x86-64.net publisher describes mixed CC BY 4.0, Apache-2.0 and Apache-2.0-with-LLVM-Exceptions field provenance. Site-served Notice and dataset raw hashes missing. AMD PPR-derived Zen 3–Zen 6 CPU fields remain excluded.
- BinPrey dataset shows 18 subsets, 3 contributors, 196,698,992 rows, 995 MB. Generator LICENSE pinned; dataset contributor rights and Parquet object hashes missing.
- Next: B.1/B.2 site license/NOTICE byte pinning and immutable dataset artifact hashes; do not ingest data until B.4 independent activity gate passes. Issue #135 remains OPEN/BLOCKED for the remaining B work.


### E.3.6.5.1-B — exact-head Windows qualification (2026-12-03)

Commit `967ece98c7a2221b1cd73176b1dc14416b5f26cb` passed all three Windows workflows:
- E.3.6.5.1 gate run 47203585372/job 144601560040: SUCCESS, 14/14, six source records, zero normative allowlist entries.
- Stage 7A run 47203585099/job 144601563138: SUCCESS, UTF-8 149 files, R2.6 170, R2.7.1–R2.7.10 158, Stage 7A 23/23, evidence binding 124 inputs. Artifact 15772428449: 12,199 bytes, SHA-256 `0e9feb80f4e413b8cdc21a18266d615ea8b50fa286799c148b5479c407cd3a47`.
- DLL profile run 47203585201/job 144601560704: SUCCESS, export 26/26, host/span 33/33, String ABI 11/11, Stage 7A 23/23. Artifact 15771154870: 4,388 bytes, SHA-256 `ed3e4cf0b35e68dd216af848d9664159c9b029b290690af81c2c30617c284131`.

These are bounded engineering qualification results, not legal/source or decoder qualification. Issue #136 tracks publisher notice and dataset artifact pins. Corpus remains 0 / NOT_FROZEN.


## 2026-12-03 — E.3.6.5.1-B.1/B.2 implementation hardening (local handoff only)

A revised implementation ZIP was generated, but **is not committed to the repository**. The first local review found and corrected four safety/accuracy defects: redirect-prone Hugging Face `resolve` routes, per-file caps whose sum exceeded the aggregate cap, an LLVM copy comparison that accepted a distinct Clang digest, and permissive replacement-decoding of malformed UTF-8. A second correction separates required metadata acquisition success from the rights gate: missing required responses now yield CLI exit 3 and the workflow preserves its diagnostic artifact even on failure.

Local checks: 23/23 offline tests PASS; Python bytecode compile PASS; workflow YAML parse PASS. Local capture could not reach any of the 11 allowlisted metadata hosts because the execution container DNS resolver returned `gaierror`; 0 response bytes were obtained and the capture CLI exited 3 as designed. This does not establish publisher endpoint availability or Windows qualification.

No dataset payload was requested or ingested. B.1 publisher raw pins remain NOT CAPTURED, independent review remains OPEN, B.2 BLOCKED, corpus 0 / NOT_FROZEN. **Next action:** apply the revised package to `audit/h4-e36-2-decoder-contract`, then exact-head qualify it on Windows and inspect the diagnostic/evidence artifact. Issue #136 remains OPEN.


## 2026-12-03 — E.3.6.5.1-B.1.P.2 hardened handoff

A further adversarial pass repaired the local B.1 metadata-capture package. The package is **not yet committed** to audit/h4-e36-2-decoder-contract; its inspected starting HEAD was f2f38a6c5963322c9929f18a4502c00c77eac22d.

Fixed defects: strict UTF-8 for the BinPrey card and ISA Database NOTICE; rejection of duplicate/malformed ISA manifest JSON; a closed-schema report validator binding every source ID to requested URL, observed final URL, role and required flag; strict row/status/byte-count/digest/header/timestamp/aggregate checks; cross-checking XED and LLVM site-copy SHA-256 against their distinct exact B.0 upstream hashes; and a separate required-content check so HTTP 200 with empty/mismatched metadata cannot pass. The capture CLI is fail-closed with exit 3 for incomplete required HTTP capture and exit 4 for required content-check failures. Every successful row records its observed final URL, which must equal the fixed requested URL.

Local evidence: publisher capture suite **37/37 PASS**; py_compile PASS; workflow YAML parse PASS; ZIP integrity and embedded SHA256SUMS PASS. The integrated branch is expected to discover 51 tests (37 new capture tests + 14 existing source-eligibility tests), but that combined count has not been run in the actual checkout. The local live diagnostic attempted 11 metadata-only URLs, received zero HTTP responses/zero bytes due DNS gaierror, produced an internally valid incomplete report and exited 3. This is not publisher availability evidence or Windows qualification.

Hardened package SHA-256: 905c8e999c51a276156767b66417a028a271962c4969471a5f34999a723704a9. B.1.P.2 action document SHA-256: a877b641097d4999bdf70fe1483670bb3e5595dba210dc7e94c5bb17c512e292. The next executable action is **E.3.6.5.1-B.1.P.2 — Exact-head Windows Publisher-Metadata Capture Qualification**: apply the package without overwriting the existing eligibility validator/tests/audit JSON, run all tests, commit, run the capture plus eligibility/Stage 7A/DLL regression workflows on exact same final HEAD, inspect the uploaded report, and bind only observed metadata hashes after review.

No dataset payload was requested, fetched, parsed or retained. ISA x86.json publisher-declared SHA remains unverified. B.1 rights/provenance remains OPEN / NOT ADJUDICATED; B.2 remains BLOCKED; corpus 0 / NOT_FROZEN; Decoder A/B NOT IMPLEMENTED; DPRB NOT RUN. Issue #136 remains OPEN.


## E.3.6.5–E.3.6.11 detailed AMD64 reverse-engineering plan — 2026-12-04

Canonical blueprint: [H4.0-E.3.6.5-to-E.3.6.11-Implementation-Blueprint.md](H4.0-E.3.6.5-to-E.3.6.11-Implementation-Blueprint.md).

- **E.3.6.5 — source eligibility/rights:** #133 and candidate audit #134 (sub-work #135–#140). Intel SDM and AMD APM/PPR-derived corpus processing remain excluded unless exact activity-specific authorization is independently established. Candidate data is not normative by default.
- **E.3.6.6 — AMD64 catalog/applicability:** #141. Build explicit schemas and coverage enumeration for a declared profile; unknown/excluded is not silently supported.
- **E.3.6.7 — corpus/freeze:** #142. Requires source-admitted vectors, two independent derivations and a third reviewer, deterministic hashes and complete coverage reconciliation.
- **E.3.6.8 — Decoder A:** #143. Table-driven Sharnou native decoder; starts only after the corpus is frozen.
- **E.3.6.9 — Decoder B:** #144. Independent staged-state-machine implementation; no shared parser/tables/semantic helpers with A.
- **E.3.6.10 — DPRB:** #145. Calibrated physical-read observation against both actual exports and adapter; PAGE_NOACCESS alone is insufficient.
- **E.3.6.11 — integration:** #146. Differential comparison, deterministic fuzz/mutation, mismatch ledger and hostile PE/import/export/relocation qualification.

No issue is closed by this roadmap. No source payload was acquired, no corpus vector was created, and no decoder or DPRB execution was performed by this planning update. Preserve the existing source-acquisition hard stops and PR #128 OPEN / DRAFT / UNMERGED.


## E.3.6.5 current-release boundary — 2026-12-04

Canonical decision: `Docs/H4.0-E.3.6.5-Current-Release-Source-Boundary.md` and matching JSON. Enforcement: `Tools/E3_6_5_1/source_boundary.py`; adversarial suite: `Tests/E3_6_5_1/test_source_boundary.py`.

**Current release: CLOSED BY EXCLUSION.** No normative source is admitted. This is an engineering admission boundary, not a legal conclusion. Independent substantive rights review is NOT RECORDED. Keep #133 and #134 OPEN for future source-specific positive admission.

Exact code/test/workflow head `9df588f4a43d478e683afac9fdb995cf4be98b95`:
- Windows E.3.6.5 run 47309662054/job 144961491422: SUCCESS, 88/88 tests; audit/activity scope reconciliation PASS; 13 source classes; allowlist 0; vectors 0; corpus NOT_FROZEN.
- Metadata-only capture run 47309661987/job 144961513033: SUCCESS; 11 records / 105,260 bytes; no candidate dataset payload retrieval/parsing/retention; BinPrey LICENSE/NOTICE 404; artifact 15828876433 (2,986 bytes, SHA-256 `187fe79b75ed5f0d196c02f7752a7d8d4b8e231222f0622c0f82377695935745`).
- Stage 7A/cross-artifact run 47309661959/job 144961457942: SUCCESS; R2.6 170; R2.7.1–R2.7.10 158; Stage 7A 23/23; evidence binding 124 inputs.

Next: issue #141 may proceed with source-neutral schemas and coverage taxonomy only, marking all forms UNKNOWN_SOURCE or OUT_OF_SCOPE. #142 remains BLOCKED_NO_NORMATIVE_AUTHORITY; no corpus, Decoder A/B, DPRB or integration claims.


## E.3.6.6 — AMD64 catalog and processor applicability (#141) — 2026-12-04

**Status:** PARTIAL_BLOCKED / BLOCKED_NO_NORMATIVE_AUTHORITY.

Source-neutral artifacts added on `audit/h4-e36-2-decoder-contract`:
- Closed Draft 2020-12 instruction-form and processor-profile schemas.
- Coverage taxonomy and deterministic CSV ledger: 25 inventory dimensions, 24 UNKNOWN_SOURCE and one OUT_OF_SCOPE for the AMD PPR-derived third-party field group.
- Empty catalog and unselected candidate profile; instruction forms = 0, supported forms = 0.
- Empty processor applicability records; processor profiles, feature interpretations, OS-state observations and errata records = 0.
- Standard-library validator, adversarial tests and exact-head Windows workflow.

No opcode semantics, source-backed forms, feature interpretations, or processor/stepping applicability are invented. Raw CPUID is observation-only. No AMD PPR fields may re-enter. The E.3.6.5 source boundary is pinned by its Git blob identity, and the pre-existing E.3.6.3 vector schema is likewise pinned. These object identities are not rights clearances.

**Windows qualification:** source-neutral scaffold PASS on exact code/test/workflow HEAD `3e05506d2029a68d638180d3cc6d96602d187833`: [run 47314856506](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47314856506), job 144979168110, Windows Server 2025 / Python 3.12.10, 117/117 combined E.3.6.5/E.3.6.6 tests, 0 failures/errors/skips, validator errors 0. Evidence artifact 15829972566 (1,832 bytes), ZIP SHA-256 `4aea93c2f02384683709bed6ea31148f5a6bdc42b6ba234fcc53c94e090a78d6`. Same HEAD cross-artifact workflow [47314856493](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47314856493): R2.6 170/170; R2.7.1–R2.7.10 158/158; Stage 7A 23/23; source encoding 166 files; evidence binding 124 inputs. Two earlier E.3.6.6 qualification attempts failed and were preserved: run 47314507320 exposed Windows CRLF/hash/CSV handling and isolated-import path issues; run 47314714791 exposed one incorrectly escaped CRLF regression fixture. Both defects were corrected before the final successful exact-head run. This qualifies scaffolding only, not a complete AMD64 profile/catalog or normative applicability.

Issue #141 remains OPEN until a normative source/profile can be admitted and all required source-backed catalog/applicability closure criteria pass. Issue #142 remains BLOCKED_NO_NORMATIVE_AUTHORITY; corpus 0 / NOT_FROZEN. Decoder A/B, DPRB and E.3.6.11 remain gated.


## E.3.6.7 — Normative corpus release dependency gate (#142) — 2026-12-04

**Engineering objective at this dependency state:** preserve the existing zero-vector, NOT_FROZEN corpus and make its release refusal machine-verifiable. Do not fabricate a specification-derived vector when E.3.6.5 admits no normative source and E.3.6.6 has zero instruction forms.

Implementation and exact-head Windows qualification:
- Readiness schema and JSON report with nine explicit BLOCKED release gates.
- 25-cell catalog-to-corpus ledger: 24 BLOCKED_UNKNOWN_SOURCE, one EXCLUDED; every row has zero normative vectors.
- Explicit discrepancy ledger NO_NORMATIVE_DERIVATIONS_PERFORMED; unresolved discrepancy count is UNASSESSED/null, not zero.
- Strict validator pins E.3.6.5/.6, E.3.6.3-B/C and the canonical empty corpus manifest.
- Exact E.3.6.3-C final release predicate is invoked through a non-mutating adapter that validates and excludes only the canonical manifest's human-readable `note` metadata from the older C predicate's input shape.
- Combined standard-library runner and Windows workflow preserve E.3.6.5/.6 and E.3.6.3-B/C regressions.

**Windows CI:** [run 47317104655](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47317104655), exact code/test/workflow HEAD `c712119d6f899493947fcb21bc3cf995ac6000fc`, job `144986833035`, Windows Server 2025 / Python 3.12.10; **192/192 passed**, 0 failures/errors/skips, source/catalog dependency gates pass. Qualification `WINDOWS_CI_PASS_BLOCKED_RELEASE_ENFORCEMENT_ONLY`. Evidence artifact [15830009570](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47317104655/artifacts/15830009570), 2,053 bytes, ZIP SHA-256 `6b4288b9c412c4362fae36a7a56a311cb7452ecc3d1b542c9370dd4577d6adbe`.

Same exact code/test/workflow HEAD cross-artifact run [47317104627](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47317104627): R2.6 170/170; R2.7.1–R2.7.10 158/158; Stage 7A 23/23; source encoding 171 files; evidence binding 124 inputs. Artifact [15830478300](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47317104627/artifacts/15830478300), 12,200 bytes, ZIP SHA-256 `de5d37f27fb1f51c00581723d9840bcbf4f9977b40c46639c3cb3cdab0231bed`.

Preserved first-attempt failure [47316919940](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47316919940): 190 tests, four E.3.6.7 assertions failed because the canonical manifest has a `note` property omitted from the older C release verifier's closed key set. Adapter now validates this exact metadata field, omits only it from the in-memory C predicate projection, and leaves the manifest byte-identical.

**Status:** BLOCKED_NO_NORMATIVE_AUTHORITY. Current corpus 0 / NOT_FROZEN. E.3.6.8/.9 unauthorized; E.3.6.10 DPRB NOT RUN; E.3.6.11 NOT COMPLETE. A green gate qualifies blocked-state enforcement only, not corpus acceptance.
- A readiness schema and JSON report with nine explicit blocked release gates.
- A 25-cell catalog-to-corpus ledger: 24 BLOCKED_UNKNOWN_SOURCE, one EXCLUDED; zero normative vectors in every row.
- An explicit discrepancy ledger with status NO_NORMATIVE_DERIVATIONS_PERFORMED. An unresolved discrepancy count is UNASSESSED, not zero.
- A strict validator that pins E.3.6.5/.6 source-of-truth objects, existing E.3.6.3-B vector schema, E.3.6.3-C derivation verifier and canonical empty corpus manifest.
- The final release predicate from E.3.6.3-C is reused and must refuse an empty package set.
- A combined standard-library test runner and Windows exact-head workflow, preserving E.3.6.5/.6 and E.3.6.3-B/C regressions.

No normative expected-result package, source payload, vector, derivation, third-party review, freeze digest, or decoder authorization is generated. A green gate qualifies blocked-state enforcement only; it is not corpus acceptance.

**Status:** BLOCKED_NO_NORMATIVE_AUTHORITY. Current corpus 0 / NOT_FROZEN. E.3.6.8 Decoder A and E.3.6.9 Decoder B remain unauthorized. E.3.6.10 DPRB requires their real exports and remains NOT RUN. E.3.6.11 remains NOT COMPLETE.


## 2026-12-04 — E.3.6.5 normative-source authority re-entry audit

- Added `Docs/H4.0-E.3.6.5-Authority-Reentry-Evidence-Audit.md` after reviewing current official Intel and AMD source notices/terms and the existing alternative-source evidence.
- Intel SDM v093 landing page is current as of 2026-10-09. Intel Terms of Use §8.1 requires express written permission for uses outside the standard informational/non-commercial personal-use grant; the SDM implementation notice is not treated as a blanket grant for CI, derived-vector publication, redistribution or commercial dataset distribution. Intel lists `copyrightagent@intel.com` for permission requests under §6.4.
- AMD APM Vol. 1 (24592 Rev. 3.24, Aug 2025) states no IP license is granted; AMD site terms restrict business/commercial/public use and require prior written permission for copying/distribution. `[AMD Public Use]` is not treated as a substitute license.
- ISA Database, x86-64.net, BinPrey and Intel XED remain curated/reference/observation classes; none supplies a primary normative AMD64 authority for this product. Details and URLs are in the authority re-entry audit.
- **No positive source admission or legal conclusion.** Independent substantive review remains NOT RECORDED. Current-release boundary remains CLOSED BY EXCLUSION; normative allowlist 0; corpus 0 / NOT_FROZEN.
- The older B.1.P.2 local handoff text was superseded: metadata-only capture was already qualified by run 47235712238 (54/54, 9/9 required endpoints); source/activity/boundary controls were included in E.3.6.7 Windows run 47317104655 (192/192) on its exact code/test/workflow HEAD. Hash capture and passing policy tests are not permission.
- **Next action:** obtain explicit source-specific written authority for the exact activities and product scope from the rights holder, then obtain independent qualified review bound to exact hashes. No payload acquisition, corpus generation, Decoder A/B, DPRB or E.3.6.11 work is authorized before these gates pass. Issues #133 and #134 remain OPEN.


## 2026-12-04 — E.3.6.5-R1.1–R1.4 permission request preparation

**Tracking:** [Issue #133](https://github.com/Sharnou/Sharnou-Compiler/issues/133); persistent status [Issue #8](https://github.com/Sharnou/Sharnou-Compiler/issues/8).

- Intel request draft: `Docs/H4.0-E.3.6.5-R1.1-Intel-SDM-Rev093-Permission-Request.md`. It covers SDM Version 093, the four logical volumes and applicable Documentation Changes, all nine activity decisions, private CI, public expected-result publication, commercial distribution, downstream customer use, and a separate Intel-only versus cross-vendor scope determination. The official Intel Terms §6.4 route `copyrightagent@intel.com` is verified. The request is **NOT SENT**.
- AMD request draft: `Docs/H4.0-E.3.6.5-R1.2-AMD-APM-Permission-Request.md`. Its schedule identifies Publication 40332 Rev. 4.09, Vol. 1 Publication 24592 Rev. 3.24, Vol. 2 Publication 24593 Rev. 3.46, Vol. 3 Publication 24594 Rev. 3.39, Vol. 4 Publication 26568 Rev. 3.26, and Vol. 5 Publication 26569 Rev. 3.16. Official AMD pages currently identify Vol. 2 Rev. 3.46 and Vol. 3 Rev. 3.39 (both 2026-10-28). The other revisions are last-recorded official identities and must be reconfirmed by AMD; secondary newer-revision claims are not treated as established. Vol. 5 is marked AMD Confidential — Distribution with NDA and remains excluded. Exact PPR inventory/revisions remain unknown. The request is **NOT SENT**.
- Routing audit: Intel's direct permission request address is verified against its published Terms §6.4. AMD's official Contact AMD directory is a verified general directory, but no dedicated public APM/PPR permission intake address was found. `DMCA@amd.com` is a takedown/counter-notice channel and is not to be used for licensing. `amd.trademarks@amd.com` is published for the separate Media Library agreement and is not assumed to cover APM/PPR permissions. AMD routing remains blocked pending direct confirmation.
- Chain-of-custody template: `Docs/H4.0-E.3.6.5-R1.3-R1.4-Contact-Routing-and-Chain-of-Custody.md`. It requires actual sent bytes, attachment hashes, recipient verification, timestamp, delivery evidence, case number, original response records and instrument hashes; no placeholder values are treated as actual evidence.
- Consolidated milestone and README links were updated. See `Docs/H4.0-E.3.6.5-Authority-Reentry-Next-Milestones.md`.

**R1 disposition:** `PREPARED_WITH_APPLICANT_IDENTITY_AND_AMD_ROUTING_BLOCKERS`. The applicant's registered legal entity, authorized representative, business contact details and submission authority are missing. No permission request has been submitted and no rights-holder response has been received.

**No downstream change:** current-release boundary CLOSED BY EXCLUSION; positive source admission BLOCKED_PENDING_AUTHORITY_AND_INDEPENDENT_REVIEW; E.3.6.6 BLOCKED; E.3.6.7 0 / NOT_FROZEN; Decoder A/B NOT AUTHORIZED; DPRB against actual exports NOT RUN; E.3.6.11 NOT COMPLETE. Candidate payload acquisition remains disabled.


## 2026-12-04 — E.3.6.5 GitHub repository source audit

Detailed evidence: `Docs/H4.0-E.3.6.5.5-GitHub-Source-Repository-Audit.md`.

- Intel `intel/SDM` inspected at commit `35eface1b7ee003a1cda95005ec5fd83de658a64` (2026-10-13). It has 741 instruction XML files and broad machine-readable preview assets, but is based on SDM Version 92 (June 2026), not the current official Version 093 (updated 2026-10-09). Intel README calls it a preview, not the official description; FAQ/announcement say it is incomplete, not yet sufficiently tested, and contains omitted instruction families/features. Its notice is not a general OSS grant; it does not grant document-derivative rights, and its software-implementation clause refers to Intel products. Repo data combines SDM and XED. **Disposition: reference-only; no source admission or payload ingestion.**
- AMD GitHub search found `amd/amd_energy`, a narrow RAPL energy driver whose README references PPRs 55570, 56176 and 55898 for selected models, not a full APM/PPR set. Its 56176 description conflicts on Family17h Model31h vs Model71h.
- `AMDESE/bmc-ppr` is a BMC DIMM Post Package Repair application, not a CPU Processor Programming Reference. `AMDESE/rasdaemon` is RAS/MCE implementation code, not a primary architecture source.
- Official AMD portal PPR candidate IDs cross-checked: 57238 (Family1Ah Models00h–0Fh C1_0.49 PUB, 2026-03-13), 57883 (Family1Ah Model11h B0 PUB, 2024-10-11), and 57930 (Family1Ah Model70h A0 PUB, 2025-06-27). These are non-exhaustive, processor-specific identity leads, not rights grants.
- Updated Intel R1.1 draft to state that the Intel SDM preview is not included in the Version 093 request and would require separate exact-commit/XED lineage scope. Updated AMD R1.2 draft with PPR candidate discovery leads and unresolved 56176 mismatch.
- No instruction XML, gzip payload, PPR ZIP, manual PDF or third-party mirror was downloaded or ingested; no vectors/derivations generated.

**R1 status remains PREPARED_WITH_APPLICANT_IDENTITY_AND_AMD_ROUTING_BLOCKERS.** R2 written permission instruments and R3 independent review do not exist. Normative allowlist 0; E.3.6.7 0 / NOT_FROZEN; Decoder A/B unauthorized; DPRB not run; E.3.6.11 incomplete.


## 2026-12-04 — User-directed no-contact decision and GitHub-only source pivot

**User directive:** Do not ask Intel or AMD for permission. No vendor permission request is to be sent.

Detailed source audit and plan: `Docs/H4.0-E.3.6.5.6-AMD-ROCm-GitHub-Only-Source-Pivot.md`.

- `amd/OPTIMA-Architecture` is AMD IT's enterprise data-intelligence/lakehouse architecture, not an AMD64 CPU/ISA repository. Its MIT license does not change that technical classification.
- `amd/aocl-utils` commit `059f9a41719c6586507ad6f0bd9095565a1bbbf1` (2026-11-11, AOCL-Utils 6.0.0) is the strongest CPU-side public lead: AMD CPUID vendor/family/model/stepping, Zen detection, feature flags, usable ISA, x86-64 levels, cache and topology. Its repository license is file-by-file BSD-3-Clause/MIT/NCSA; the inspected CPUID implementation/header files carry BSD-3-Clause notices. Only individually audited files may be reused under their notices and terms. The `Library/Tests/Cpuid/Mock/simnowdata/` profile files lack separate visible provenance/license evidence in the inspected records and remain QUARANTINED / NOT_ADMITTED.
- `amd/Linux_ISP_Kernel` is a GPL-2.0 Linux kernel tree with CPUID CSV and AMD x86 CPU/IBS/MCE/SMCA implementation paths. Reference only; no direct source import into Sharnou under the current licensing model.
- `amd/amd_energy`, `amd/amd_hsmp`, `amd/apml_modules` are narrow GPL system/energy-management implementations pointing at PPRs; they do not contain a complete AMD64 ISA reference.
- `ROCm/amdgpu-isa-spec` (Apache-2.0 with LLVM Exceptions) documents AMDGPU/GFX ISA (including GFX950), not AMD64 CPU ISA. ROCm LLVM and rocm-systems are GPU compiler/emulation references in a separate namespace.
- `amd/esmi_ib_library` is an NCSA telemetry-management library; `amd/embedded-x86-ai` is BSD-3 workshop/tutorial material with separate Ryzen AI EULA caveats, not a CPU ISA corpus.

R1.1/R1.2 permission-request drafts and R1.3/R1.4 routing record are now marked SUPERSEDED / DO NOT SEND. The previous action to submit requests is cancelled. No vendor contact or permission request occurred.

**New active sequence:** NC.1 pinned repository/license ledger; NC.2 AOCL-Utils CPUID source boundary (keep unverified mock data excluded); NC.3 Sharnou AMD CPUID/Zen feature profile; NC.4 license-compatible open-source x86 decoder implementation-oracle matrix; NC.5 deterministic **non-normative** compatibility corpus; separate GFX-NC.1 AMDGPU ISA workstream.

**No normative-gate promotion:** current-release source boundary CLOSED BY EXCLUSION; positive normative admission BLOCKED; E.3.6.6 BLOCKED; E.3.6.7 0 / NOT_FROZEN; Decoder A/B NOT AUTHORIZED under the existing normative contract; DPRB NOT RUN; E.3.6.11 NOT COMPLETE. No manual/PPR payload, AMDGPU doc payload or AOCL SimNow profile data was ingested.


## NC.1-A user-linked payload/compiler source audit — 2026-12-04

The user-supplied AMD/OpenCL, AMD-SP, Radeon driver, Hyper-V reset, AMD organization, ROCm, and GitHub stability-fix sources were reviewed and recorded in `Docs/H4.0-E.3.6.5.6.1-Linked-Payload-Repository-Audit.md/.json`.

Disposition: no drop-in Sharnou AMD64 compiler payload or demonstrated Sharnou compiler defect. `msoos/amdmiscompile` is an old OpenCL GPU differential reproducer with no root LICENSE in the inspected tree and an invalid suggested semantic edit; no code copied or run. AMD-SP exploit research is excluded. The Radeon PowerShell/C# workarounds are system-level only and were not executed. OPTIMA is unrelated; IRON is XDNA NPU; AMDGPU/GFX950 remains a separate GFX track. AOCL-Utils is the NC.2 CPUID/profile lead with file-by-file BSD/MIT/NCSA review required; SimNow mock data stays quarantined. The stability-fix topic points to a privileged registry/service/power/display utility which must not be run.

Offline validator/tests/workflow added. Local preflight 15/15 passed on Python 3.13.5; exact-head Windows workflow pending. NC.1 user-link screen complete; full NC.1 inventory remains partial. Normative allowlist 0; E.3.6.6 forms 0; E.3.6.7 0/NOT_FROZEN; Decoder A/B not authorized; DPRB not run; E.3.6.11 incomplete. No vendor contact, payload acquisition, or payload execution.

### NC.1-A user-linked payload audit — exact-head Windows result

- Implementation/head: `d874e7c74ef9c0568b8acda7ead48eb1fc520bbf`.
- NC.1 audit workflow [47334417578](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47334417578): SUCCESS, 13/13, zero failures/errors/skips.
- Existing Stage 7A [47334417408](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47334417408) and PE32+ DLL Export Profile [47334417438](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47334417438) also passed on the same exact head.
- Scope is source-ledger/validator qualification plus inherited regressions only. No third-party payload, compiler or driver was executed/imported. Full NC.1 inventory remains PARTIAL_OPEN; NC.2 AOCL-Utils source boundary is next. Normative allowlist 0; corpus 0/NOT_FROZEN.

### NC.2 — AOCL-Utils CPUID source boundary

- Tracking issue: [#147 — AOCL-Utils CPUID source boundary and licensed reuse candidate](https://github.com/Sharnou/Sharnou-Compiler/issues/147).
- Upstream AOCL-Utils 6.0.0 commit `059f9a41719c6586507ad6f0bd9095565a1bbbf1`, Git tree `cf53c91406151ad2be61a92738980430a85d9f4b`.
- The root license is file-by-file; the minimal pure-C CPUID core candidates `cpuid_core.h`, `cpuid_flags.h`, `au_platform.h` each have BSD-3-Clause headers. All other C++ wrappers, test/build files, generated header and generator are classified separately.
- Static blockers: Windows generic nonzero ECX subleaf not preserved; `usable` flags equal `avail` without XGETBV/XCR0; Zen table comments identify MockTest.hh as ground truth; feature-map has no per-row normative lineage; family parsing is limited to 17h–1Bh.
- SimNow subtree 255 blobs / 85 directories is unread and quarantined.
- No source copied, no AOCL build/tests, no native CPUID execution, no external toolchain, no vendor contact.
- NC.2 source boundary COMPLETE_STATIC_AUDIT_PENDING_WINDOWS_LEDGER_CI. NC.1 whole-repository-wide license census remains PARTIAL_OPEN. The three BSD3 files are reuse candidates only; Sharnou integration is not implemented. E.3.6.5/6/7 normative gates remain zero/blocked.

### NC.2 — AOCL-Utils CPUID boundary exact-head result

- Tracking issue: [#147](https://github.com/Sharnou/Sharnou-Compiler/issues/147).
- Final exact code/test/workflow HEAD: `15b2be2f1474b064ef2ad031188e2a6164e6b7a8`.
- Windows workflow [47338229086](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47338229086): SUCCESS; **19/19**, 0 failures, 0 skipped.
- All 48 ledger file records reconcile to the pinned AOCL upstream Git tree with zero blob-ID/tree-size mismatches.
- Initial run [47337663415](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47337663415) failed two test assertions caused by inconsistent formatting of the F002 disposition string; the test/validator expectation was corrected. Run [47337843579](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47337843579) then passed 19/19; the final exact-head run passed again after correcting the core-header tree size.
- No AOCL build, native CPUID execution, source import, SimNow read, external compiler, or vendor contact occurred.
- Disposition: NC.2 WINDOWS_CI_PASS_19_OF_19; minimal three-file BSD-3-Clause source-reuse candidate only. NC.1 full repository-wide license census PARTIAL_OPEN. Normative E.3.6.5/6/7 states unchanged.


## NC.3 — Sharnou-native AMD64 processor observation (2026-12-04)

- Tracking issue: [#149](https://github.com/Sharnou/Sharnou-Compiler/issues/149).
- Design: `Docs/NC.3-Sharnou-Native-AMD64-Processor-Observation-Design.md`; machine contract: `Docs/NC.3-Processor-Observation-Contract.json`.
- Status: DESIGN_ONLY / NOT IMPLEMENTED / NOT WINDOWS-QUALIFIED. No native instruction execution, external program download/install, source import, C++ wrapper, or CMake file.
- Required contract: exact CPUID leaf/subleaf, atomic four-register result, separate CPUID_REPORTED/OS_USABLE states, guarded XGETBV/XCR0, per-logical-processor group-aware snapshots, affinity restoration, explicit failure statuses, and mandatory REA license/provenance gate.
- Hard exclusions: C++ wrappers/source, CMake, third-party tools/programs, SimNow mock data, vendor contact, decoder/corpus promotion.
- Normative E.3.6.5–E.3.6.11 gates remain unchanged and blocked as recorded in session state.


## NC.3A — Processor observation schema and adversarial validation (2026-12-04)

- Tracking design issue: [#149](https://github.com/Sharnou/Sharnou-Compiler/issues/149).
- Separate implementation branch: `nc3a/processor-contract-validation`, based on `audit/h4-e36-2-decoder-contract` at `5438dab18ee7668595d1211842bc2e51820ad87f`. PR #128 branch was not advanced.
- Exact code/test/workflow qualification head: `54b1e164e3dbb7146a4ef41edd6e95c4ebf364a3`; Windows Actions run [47343719150](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47343719150), job `145077993075`: **62/62 pass**, 0 failures, 0 errors, 0 skips, Windows Server 2025, Python 3.12.10 already present on runner.
- Artifact [15847431149](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47343719150/artifacts/15847431149), ZIP SHA-256 `8e12bafbcc8a4f72a0702bf0ebc06a77a684d6e3c1024322b84c357eeb4748ea`.
- Scope: closed JSON schema and pure-standard-library semantic validator for CPUID requests/results, feature state, XGETBV prerequisites, affinity records and processor snapshots. Adversarial coverage includes exact input pair preservation, four-register atomicity, invalid status/register combinations, OS_USABLE contradictions, XSAVE/OSXSAVE gate, uint64 exactness, affinity failure, topology changes, strict JSON and unknown properties.
- Initial failed run 47343490231 identified the uint64 max rounding issue; correction made schema bound an exact integer. Run 47343711856 passed 58/58; final head passed 62/62.
- PC rule: only `Sharnou Engine.exe` may be downloaded/installed on the user's PC. CI used a pre-provisioned runner runtime only; no package/toolchain installation. No external program was installed on user's PC.
- Qualification is static contract enforcement only. No CPUID/XGETBV instruction, XCR0 read, affinity change, hardware profile, native Sharnou build or runtime test occurred.
- REA remains mandatory for all external code/data/docs; preserve applicable copyrights, notices, licenses, attribution and redistribution conditions. No C++ wrapper, CMake, AOCL source, SimNow data or vendor contact.
- Status: NC.3A WINDOWS_CI_PASS_62_OF_62; NC.3B NOT STARTED. E.3.6.5 admission BLOCKED; E.3.6.6 BLOCKED; E.3.6.7 0 / NOT_FROZEN; Decoder A/B NOT AUTHORIZED; DPRB NOT RUN; E.3.6.11 NOT COMPLETE.


## NC.3B — native CPUID readiness and NC.3B.1 stack-probe repair (2026-12-04)

- Audit: Docs/NC.3B-Native-CPUID-Readiness-Audit.md.
- Machine decision: Docs/NC.3B-Readiness-Decision.json.
- NC.3B.1 report: Docs/NC.3B.1-Stack-Probe-Fix-and-Windows-Qualification.md.
- Tracking issue #151. Branch nc3b/readiness-audit.
- Decision: NO_GO_FOR_CPUID_EXECUTION. CPUID and XGETBV have not been emitted or executed.
- Stack-probe blocker FIXED/WINDOWS_CI_PASS for tested 0x36A0 frame. Exact-head combined run 47352333507 (R2.6 170, R2.7 158, frozen Stage 7A 23, stack probe step success, 124-file exact-head evidence binding) and DLL/host/ABI run 47352333682 (26/26, 33/33, 11/11, Stage 7A 23/23, stack probe 4/4). Isolated 47352234261 passed 4/4.
- Frozen Test-Stage7A.ps1 restored to original 23-case blob; new stack-probe test is separate. No R2.7 source pin changes to old workflows.
- Remaining blockers: RBX preservation, unwind policy and OS tests, result-buffer ABI ownership/length freeze, no CPUID native tests.
- Next: NC.3B.2 RBX call-boundary preservation, NC.3B.3 unwind/exception boundary, NC.3B.4 wire ABI, NC.3B.5 disabled-execution emitter fixture, NC.3B.6 GO/NO-GO for actual CPUID. Later NC.3C processor-group API import/linker/verifier, NC.3D XGETBV/XCR0, NC.3E provenance profiles, NC.3F logical processor snapshots, NC.3G Engine integration.
- User-PC policy: only Sharnou Engine.exe may be downloaded/installed. REA mandatory. No C++, C++ wrappers, CMake, external compiler/assembler/linker, SimNow or vendor contact.
- E.3.6.5 admission BLOCKED; E.3.6.6 BLOCKED; E.3.6.7 0/NOT_FROZEN; Decoder A/B NOT AUTHORIZED; DPRB NOT RUN; E.3.6.11 NOT COMPLETE.


## NC.3B exact candidate cross-gate rerun — 2026-12-04

- Current candidate head 2e303b5f27ca2da9a527b2a68dd23fbf015bebc1, branch nc3b/readiness-audit. Windows run [47354563013](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47354563013), job 145115539780: SUCCESS; NC.3A 62/62; R2.6 170/170; R2.7 158/158; frozen Stage 7A 23/23; stack-probe 4/4; R2.7.10 binding 124 inputs PASS.
- Artifact 15851541082, 12,205 bytes; SHA-256 08bca1aad403d38e7a4060ffb524642a85821ec512c2632ce5323966f26b9fd1.
- The NC.3A contract tests are now part of the NC.3B branch workflow. This does not execute CPUID or XGETBV.
- CPUID remains NO_GO: RBX preservation, unwind policy and four-register buffer ABI remain open. Stack probe fixed for tested 0x36A0 frame. Next NC.3B.2 RBX caller-sentinel proof.


## 2026-12-05 — NC.3B.4 Windows x64 SEH continuation

**Source baseline:** C1 exact candidate `3e7d0217ab40f48404d91a00fcd04c31c10c0e01`; branch `nc/nc-3b-4c-1-native-seh-personality`.  
**Roadmap:** `Docs/NC.3B.4C.2-to-4G-Windows-SEH-Implementation-Roadmap.md`.

- PRs #167–#172 remain OPEN / DRAFT / UNMERGED. C1 exact-head Windows run [47464161081](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47464161081) passed 41/41. Evidence artifact 15908777508, SHA-256 `fc67c60febbf3316a0de961e5e6992867e87043009e927e2a92dc3ff2ad26cd8`.
- Same-head inherited evidence: B1 46/46; B2 74/74; B3 32/32 plus 22 mutation rejections; B4.4 42/42; NC.3B.3F aggregate acceptance passed.
- C1 remains direct function-pointer ABI proof. It has not invoked the OS dispatcher: RaiseException not called; native_dispatch_enabled=false.
- New milestone issues: C2 #173; C3 #174; C4 #175; 4D #176; 4E #177; 4F #178; 4G #179. They are sequential work items, not evidence of implementation completion.
- C2's preferred trace is a test-only INT3 at the generated personality entry observed through a parent Windows debugger. Pass the original RaiseException first-chance event to the OS using DBG_EXCEPTION_NOT_HANDLED; consume only the exact personality breakpoint with DBG_CONTINUE; capture last-chance termination and child exit. Do not call the personality directly or substitute VEH.
- C3 API selection must be proven against the final PE Import Directory. Microsoft Learn lists RtlUnwind and RtlUnwindEx as Kernel32.dll/Kernel32.lib requirements; actual generated import table and runtime resolution remain authoritative.
- Every stage remains a separate exact-head Windows x64 gate. No compiler baseline promotion, merge, release, CPUID or XGETBV is authorized.
- The M1-M6 83-case bundle must be present and hash-pinned before G can claim frozen regression parity; if absent, G remains blocked for that gate.
- All non-SEH blockers and the CPUID NO_GO decision are preserved; this register entry does not adjudicate unrelated E.3.6.5–E.3.6.11 source/corpus issues.



## 2026-12-05 - NC.3B.4C.2 feasibility audit and dependency repair

**Classification:** REPOSITORY PRESENT / STATIC REVIEWED. No compiler source/test/workflow code was changed in this session; no C2 native build or Windows test was run.

A source inspection found a hard predecessor gap that invalidates the original one-step C2 implementation order:

- C1 emits `SharnouSehPersonality` as a compiler-owned native leaf in `ledger.leaf_ranges`, not in `ledger.functions`.
- `Stage0/NC3B3BUnwindEncoder.ps1` resolves `handler_symbol` only from ordinary `ledger.functions`.
- `Stage0/NC3B3CPeExceptionIntegrate.ps1` independently resolves the final HandlerRVA target only from `ledger.functions`.
- Existing B1/B2 tests map ordinary functions to ordinary function handlers; C1's 41/41 direct-callback suite did not exercise a handler map. The actual personality-leaf target path is therefore NOT QUALIFIED.
- C1's native DLL profile also does not demonstrate a Sharnou-generated EHANDLER owner frame calling `KERNEL32.dll!RaiseException`. A host-side P/Invoke would not meet the required same-frame/import proof.

**Dependency repair:**
1. [#181 - C2A](https://github.com/Sharnou/Sharnou-Compiler/issues/181): manifest-bound admission of only the exact native personality leaf; synchronized encoder, final PE integrator and independent B3 raw-PE verifier; zero-scope 32-byte HandlerData and mutation tests.
2. [#182 - C2B](https://github.com/Sharnou/Sharnou-Compiler/issues/182): test-only generated same-frame RaiseException call; actual final KERNEL32 import-directory/IAT proof; child-local 3-argument exception envelope.
3. [#173 - C2C](https://github.com/Sharnou/Sharnou-Compiler/issues/173): parent-debugger trace proves OS entry at loaded-image-base + independently parsed HandlerRVA. Pass the originating application exception to Windows with DBG_EXCEPTION_NOT_HANDLED; consume only the exact test personality breakpoint with DBG_CONTINUE.

C3 remains blocked on the complete C2A -> C2B -> C2C chain. C4 and 4D-4G remain sequentially blocked. Implementation branches must chain from each exact qualified predecessor; the documentation-only #180 branch is not an implementation base.

The C2A/B/C issue contracts and roadmap were updated in documentation PR #180. PR #172 C1 remains OPEN / DRAFT / UNMERGED with its existing 41/41 Windows CI PASS. No C1 evidence was reclassified, no source implementation was changed, no workflow was run, and CPUID/XGETBV remains NO_GO / NOT EXECUTED.


## 2026-12-05 — NC.3B.4C.2A implementation candidate

- **Issue:** [#181](https://github.com/Sharnou/Sharnou-Compiler/issues/181)
- **Implementation PR:** [#183](https://github.com/Sharnou/Sharnou-Compiler/pull/183), OPEN / DRAFT / UNMERGED.
- **Base:** exact C1 qualified source head `3e7d0217ab40f48404d91a00fcd04c31c10c0e01`.
- **Candidate head:** `f0d8f3ab4b158a5dc0f212cf27f106960e8c0037`.
- **Source changes:** manifest-bound personality-leaf admission in the B1 encoder; independent final raw PE validation in the NC.3B.3C integrator; compiler wiring; C2A positive/negative PowerShell fixture; independent B3 raw-PE validation and mutation coverage; C2A exact-head Windows workflow.
- **CI:** push [47471910709](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47471910709) and PR [47471914691](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47471914691). At this document update, both current-head jobs had passed the new C2A fixture and independent-verifier steps; inherited Windows regressions/final exact-head report checks were still running. C2A remains PENDING / NOT ACCEPTED.
- **Do not start C2B:** it requires both full C2A exact-head runs to pass, including C1 and B1-B4.4/NC.3B.3F inherited gates with no required skips.
- C2B #182 and C2C #173 remain blocked; C3-C4 and 4D-4G remain sequentially gated. CPUID/XGETBV remains NO_GO / NOT EXECUTED.


## 2026-12-05 — NC.3B.4C.2A exact-head Windows qualification PASS

- **Implementation PR:** [#183](https://github.com/Sharnou/Sharnou-Compiler/pull/183), OPEN / DRAFT / UNMERGED.
- **Qualified exact head:** `3f3112b69435d232c84e55b25928dd5063d5de3b`, based on C1 exact head `3e7d0217ab40f48404d91a00fcd04c31c10c0e01`.
- **Push:** [47472800441](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47472800441), SUCCESS. **PR:** [47472804870](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47472804870), SUCCESS. Both completed all 31 workflow steps without failure or skipped required gates.
- C2A fixture 21/21; independent B3 verifier 57/57, with 22 C2A-specific malformed-manifest/leaf mutation rejections and 22 inherited B3 mutation rejections.
- Full inherited C1, B1/B2/B3/B4.4, NC.3B.3F, NC.3A, R2.6 and R2.7 suites passed at the exact candidate head.
- Push evidence artifact 15911549372 SHA-256 `37a0353a35fcc9c7997b88f1ca5ccae996bb9cf9214bfc0dcdc1909173d4f2de`; PR artifact 15912950734 SHA-256 `4d63ee42aac154387cef1db0e5cf916685c4777e11ade93b3c22b4eac9261b58`.
- Final PE SHA-256 `dac6ac3329bb9c79412bfc17b35750bfc8cdf389412393a9b5405ff4b2557f64`; HandlerRVA 0x111A; personality bytes `B8 01 00 00 00 C3`; one ordinary EHANDLER owner; no fabricated personality .pdata record; 32-byte zero-scope HandlerData in read-only/non-executable .xdata.
- C2A establishes only manifest-bound HandlerRVA admission. It does not establish dispatcher invocation, catch/transfer or cleanup. Native dispatch remains disabled.
- **Next executable:** C2B #182, from exact qualified C2A head `3f3112b69435d232c84e55b25928dd5063d5de3b`; prove a generated same-frame RaiseException call and actual KERNEL32 import/IAT. C2C #173 waits on C2B. C3-C4/4D-4G remain sequentially gated.


## 2026-12-05 — NC.3B.4C.2B.1 exact-head Windows qualification PASS

- **Issue:** [#184](https://github.com/Sharnou/Sharnou-Compiler/issues/184); aggregate C2B [#182](https://github.com/Sharnou/Sharnou-Compiler/issues/182).
- **Implementation PR:** [#187](https://github.com/Sharnou/Sharnou-Compiler/pull/187), OPEN / DRAFT / UNMERGED.
- **Parent:** exact C2A-qualified head `3f3112b69435d232c84e55b25928dd5063d5de3b`.
- **Qualified candidate:** `4b9093dc5c9b6c096efc8e2faf7bc2d1b7b7151a`, branch `nc/nc-3b-4c-2b1-raiseexception-import`.
- **Windows push:** [47479818851](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47479818851), SUCCESS. **Windows PR:** [47479825887](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47479825887), SUCCESS. Both use the identical exact head, all required steps passed, no skip/failure.
- **C2B.1 assertions:** 23/23 PASS on both workflows. The compiler emitted an opt-in call from the same exported EHANDLER owner frame; independent raw PE parsing proved the single `KERNEL32.dll!RaiseException` import, exact descriptor/ILT/IAT/name data, call bytes, local envelope/vector, shadow space and stack alignment. The default DLL import-free profile and mutation rejects passed.
- **Final DLL:** 4,608 bytes; SHA-256 `04b0b40b0c4512a7725a7498f8fbadfbd199dba4b994f26ecf46aaabd4cd8ab2`. Callsite RVA 0x10D7, bytes `FF 15 A3 1F 00 00`; IAT RVA 0x3080; HandlerRVA 0x1100.
- **Evidence artifacts:** push [15915726370](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47479818851/artifacts/15915726370), SHA-256 `534638e4eb909da077736d369a4fee8cdaa28a1c7081412313cca0129007acd5`; PR [15915249047](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47479825887/artifacts/15915249047), SHA-256 `d8caf7ff5e94460ee0f2082d4b741bdab9cddd0113e446f0718f274a15bd66e1`. Extracted final PE and evidence JSON matched across both artifacts.
- **Do not mark C2B complete:** C2B.1 only emits and verifies the image; it did not load or execute the DLL, call RaiseException, or observe first-chance/dispatcher/handler entry. Next [C2B.2 #185](https://github.com/Sharnou/Sharnou-Compiler/issues/185), then [C2C #173](https://github.com/Sharnou/Sharnou-Compiler/issues/173). C3-C4 and 4D-4G remain sequentially blocked.
- CPUID/XGETBV remains NO_GO / NOT EXECUTED. Frozen M1-M6 83-case baseline presence and hash pin remain mandatory for 4G acceptance.


## 2026-12-05 — NC.3B.4C.2B.2 implementation candidate generated; Windows qualification pending

- **Tracking:** [C2B aggregate #182](https://github.com/Sharnou/Sharnou-Compiler/issues/182); [C2B.2 implementation gate #185](https://github.com/Sharnou/Sharnou-Compiler/issues/185); [next C2C gate #173](https://github.com/Sharnou/Sharnou-Compiler/issues/173).
- **Qualified parent:** exact C2B.1 head `4b9093dc5c9b6c096efc8e2faf7bc2d1b7b7151a`, already Windows-qualified by push [47479818851](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47479818851) and PR [47479825887](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47479825887). C2B.1 emitted the 4,608-byte PE (SHA-256 `04b0b40b0c4512a7725a7498f8fbadfbd199dba4b994f26ecf46aaabd4cd8ab2`) with the sole `KERNEL32.dll!RaiseException` import.
- **C2B.2 candidate branch:** `nc/nc-3b-4c-2b2-windows-raiseexception-debug-r2`, created from that exact C2B.1 head. The candidate adds a documented Windows debugger harness in an isolated child, no-raise loader control, actual export invocation, live IAT/export address checks, first-/last-chance exception forwarding, remote envelope read, parent/child survival/exit evidence, schema/validator, and exact-head Windows workflow.
- **Files:** `Tests/Test-NC3B4C2B2WindowsRaiseException.ps1`; `Tests/Validate-NC3B4C2B2Evidence.py`; `Schemas/NC3B/NC3B4C2B2-Windows-RaiseException-Evidence-v1.schema.json`; `Docs/NC.3B.4C.2B.2-Windows-RaiseException-Debugger-Qualification.md`; `Docs/NC.3B.4C.2-to-4G-Windows-SEH-Implementation-Roadmap.md`; `.github/workflows/nc3b4c2b2-windows-raiseexception-debug.yml`; AI state/plan/README updates.
- **Qualification:** implementation candidate only. No Windows push/PR result is being claimed here; the assistant did not execute the native harness. Candidate must pass both exact-head Windows Server 2025 AMD64 runs, at the same final SHA and with zero required skips/failures, before C2B.2 is marked PASS.
- **C2B.2 evidence boundary:** prove the child actually calls the C2B.1 owner export and its loaded IAT resolves to the Windows RaiseException target; capture code `0xE0530001`, noncontinuable flags, three ULONG_PTR arguments, Sharnou ABI tag, child-local SENV and cookie; forward both first-/last-chance notifications with `DBG_EXCEPTION_NOT_HANDLED`; capture abnormal child exit and continuing parent. Keep all handler-entry/dispatch/catch/cleanup/CPUID/XGETBV flags false.
- **Do not start C2C yet:** #173 remains blocked until C2B.2 independently passes. Once qualified, C2C must separately observe the exact loaded-image-base + HandlerRVA breakpoint and consume only that test-only INT3 with `DBG_CONTINUE`. C3/C4/4D-4G remain sequentially blocked; 4G also requires the frozen M1-M6 83-case baseline presence and hash pin.
- **Unchanged controls:** predecessor PRs remain open/unmerged; no default-branch promotion or release; CPUID/XGETBV remains NO-GO / NOT EXECUTED; no compiler backend, linker, runtime or Engine source was changed in this candidate.


## 2026-12-05 — C2B complete; C2C implementation candidate generated

- **Qualified C2B.2 parent:** `e124473d9d7402dd977ce30bf5192c56f3125cbd`. Push #47484592346 and PR #47484596248 both completed Windows Server 2025 AMD64 SUCCESS, 34/34 steps, zero failures/skips and 15 PASS / 0 FAIL C2B.2 evidence assertions. Artifact/evidence digests are recorded in #185.
- **C2B aggregate:** #182 is COMPLETE / QUALIFIED. C2B.1 #184 and C2B.2 #185 remain tracked as separate exact-head qualification gates; PR #188 remains OPEN / DRAFT / UNMERGED.
- **Current executable milestone:** [NC.3B.4C.2C #173](https://github.com/Sharnou/Sharnou-Compiler/issues/173). Candidate branch `nc/nc-3b-4c-2c-windows-handler-entry-int3` was created directly from exact C2B.2 head `e124473d9d7402dd977ce30bf5192c56f3125cbd`.
- **Candidate files:** C2C PowerShell harness, syntax parser gate, closed JSON evidence schema, Python evidence validator, Windows Server 2025 AMD64 push/PR workflow and protocol documentation. The raw image parser cross-checks final PE, .pdata/.xdata, EHANDLER, HandlerRVA, SHAR_EH_DATA, import/IAT, native manifest, ownership ledger, unwind metadata and PE link map. Runtime tests cover no-raise, single-frame and recursively nested two-frame owner execution.
- **C2C qualification:** NOT YET WINDOWS-QUALIFIED. No C2C native PowerShell or Windows debugger test has yet completed on GitHub Actions. Require same-final-SHA push and pull_request Windows SUCCESS, zero required skips/failures, schema-valid report, and independently inspected/hash-bound artifacts. No PASS should be inferred from implementation source or workflow creation.
- **Acceptance boundary:** only isolated test-fixture EHANDLER entry is enabled. The exact loaded-base + HandlerRVA breakpoint is the only test INT3 consumed; exact single-step returns EAX=1 / `ExceptionContinueSearch`. Forward original application exception first-/last-chance notifications with `DBG_EXCEPTION_NOT_HANDLED`. No on-disk PE patch, direct personality call, catch transfer, UHANDLER cleanup, production runtime dispatch, CPUID or XGETBV.
- **Successor gate:** C3 #174 remains blocked until C2C independently passes the two exact-head Windows qualification gates. C4 #175 and 4D-4G remain strictly sequential. No merge, default-branch promotion or release is authorized.

## 2026-12-05 — C2C complete; C3.0 API/import admission is the current gate

- **C2C #173:** COMPLETE / exact-head Windows-qualified on `2035d416bc5997175ad9a6f126fd1832d0db5dd9`; push #47517434501 and PR #47517439013 each SUCCESS (36/36, zero failures/skips). PR #189 remains OPEN / DRAFT / UNMERGED. Do not restart or duplicate C2C.
- **C3 aggregate #174:** current stage is C3.0, not C3.1 or C3.2. C3.0 PR #190 is OPEN / DRAFT / UNMERGED on `nc/nc-3b-4c-3-os-mediated-catch-unwind`, directly from the C2C qualified head.
- **C3.0 corrected SDK parser:** the installed `winnt.h` yields four `RtlUnwindEx` declarations, including two allowed sixth-parameter spellings: `PUNWIND_HISTORY_TABLE HistoryTable` and `PVOID HistoryTable`. The corrected parser validates every occurrence, permits only these two pointer forms, requires at least one typed declaration, fixes the first five parameter types/names/order, records counts and canonical typed signature hash. `RtlUnwind` remains an exact four-parameter comparison. The closed schema and Python validator validate all variant counters and recompute declaration hashes.
- **Earlier failures, not qualification:** `e06f4d2881b20072672fc7146d905a58dae1d3a0` failed because the SDK header had four textual declarations and the parser required one. `a163630a404a52d40643d6ff33017ea2febd76b5` failed closed because the repeated declarations included the typed and opaque final pointer spellings. Neither SHA produced a passing C3.0 report. The current source/schema/validator have been refined to preserve those variations rather than pick an arbitrary prototype.
- **C3.0 acceptance:** same-final-SHA Windows Server 2025 AMD64 push and pull_request SUCCESS; zero required skips/failures; PowerShell parse; Windows SDK signature/SDK header hash; actual final PE KERNEL32.dll descriptor, `RaiseException` and `RtlUnwindEx` ILT/IAT, callsite bytes, live loader-resolved IAT equality; >=20 rejected import mutations; C2B.1 single-import preservation; deterministic import-free default profile; independent schema/raw-PE validator; inspect and SHA-256-bind both archives and embedded evidence.
- **C3 sequence:** C3.1 #191 deterministic current-frame catch-scope selection (no transfer) stays BLOCKED until C3.0 PASS. C3.2 #192 real OS-mediated control transfer stays BLOCKED until C3.0 and C3.1 independently pass. C3.3 #193 owns end-to-end Windows transfer qualification. C4 cleanup and 4D–4G remain sequential.
- **Hard boundary:** C3.0 never invokes RtlUnwindEx, never changes CONTEXT, selects a catch, transfers control, executes cleanup, owns/releases exception objects or enables CPUID/XGETBV. CPUID/XGETBV remains NO-GO / NOT EXECUTED; all implementation PRs stay open/unmerged.

## Current engineering status — 2026-12-05 — C3.0 accepted; C3.1 authorized

C3.0 (#190) is COMPLETE / EXACT-HEAD WINDOWS-QUALIFIED on source/workflow SHA `db0732c287f7739007eaa447ae27bef44b52fe9`, directly based on qualified C2C parent `2035d416bc5997175ad9a6f126fd1832d0db5dd9`.

Exact-head Windows Server 2025 AMD64 push run [47527833733](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47527833733) and pull_request run [47527838882](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47527838882) both completed SUCCESS with 40/40 successful steps, zero failures and zero skips. Both downloaded evidence archives were independently inspected; each closed-schema report validates, binds the same exact head, and records 47 PASS / 0 FAIL plus 27 malformed-import rejection cases.

- Push artifact #15935991779: ZIP SHA-256 `15709394754a0ff5eeb1c43bfd60e09957353fc82d9c87062759b45d47251408`; embedded evidence SHA-256 `df528d2e7c2b5fbf39bf6b8a0fb90ad6c5ea1298e84d0d0a7de0cc11498a2aaa`.
- PR artifact #15935802235: ZIP SHA-256 `527af3dc46e2420e4807531e57568ba381e46cfeb1273f7e26a8900582ca98cb`; embedded evidence SHA-256 `75fa8fad2a44fe15ac869d822879ee33888e7e916477f3165a60b764a490a19c`.
- Final PE SHA-256: `bca9d8cab297d22261854c9e0f34627003a4571b900beefe33d55d200c23298c`.
- Windows SDK: `10.0.26100.0`; winnt.h SHA-256: `797b974b2c95697bcb28a4c1d7ca33d9b0be602b4e0b28118fb1edf770d82d21`.
- Raw PE: exactly one `KERNEL32.dll` descriptor and exactly the named imports `RaiseException` and `RtlUnwindEx`; import directory 40 bytes; IAT directory 24 bytes; matching ILT/IAT entries and terminators; writable/non-executable `.idata`. Live loaded IAT slots equal the corresponding Kernel32 `GetProcAddress` exports. The C2B.1 one-import profile and default no-opt-in import-free deterministic DLL remain preserved.

C3.0 did **not** invoke `RtlUnwindEx`, select a catch, mutate `CONTEXT`, transfer control, execute cleanup, or enable CPUID/XGETBV. This is API/import admission only.

**Next executable target: C3.1 (#191)**, authorized on the implementation branch `nc/nc-3b-4c-3-1-catch-scope-selection`, whose base is the exact qualified C3.0 head above. C3.1 may implement only deterministic, side-effect-free `SHAR_EH_DATA_V1` catch-scope selection/validation for the current personality frame using the callback's actual `EstablisherFrame`. It must not invoke `RtlUnwindEx`, mutate `CONTEXT`, execute catch code, transfer control, run cleanup, own an exception object, or execute CPUID/XGETBV. No local match returns `ExceptionContinueSearch`; Windows, not a Sharnou stack scan, searches outer frames.

C3.2 (#192) remains blocked until C3.1 independently passes same-final-SHA Windows push/PR qualification with no required skips and inspected/hash-bound artifacts. C3.3 (#193), C4 and 4D–4G remain sequentially gated. C3.0 PR #190 remains OPEN / DRAFT / UNMERGED; no merge/default-branch promotion/release occurred.


## 2026-12-05 — NC.3B.4C.3.2.2-B.1 pointer ABI candidate

- **Tracking:** aggregate B [#202](https://github.com/Sharnou/Sharnou-Compiler/issues/202); B.1 subissue [#204](https://github.com/Sharnou/Sharnou-Compiler/issues/204); implementation draft PR [#203](https://github.com/Sharnou/Sharnou-Compiler/pull/203).
- **Branch:** `nc/nc-3b-4c-3-2-2b-nonleaf-callback-helper-abi`.
- **Implemented candidate:** `Stage0/SharnouCompiler.ps1` now has a distinct Pointer type, qword incoming parameter homing/local storage, single-slot 64-bit call marshalling, strict type rejection and bounded pointer operations. `Tests/Test-NC3B4C322B1PointerAbi.ps1` exercises full-width pointer values, all four register slots and adversarial type/slot errors.
- **Preliminary Windows push run:** [47572521986](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47572521986), candidate SHA `2561800161cad9cf13730d02a16a71ddcde53fbd`: B.1 13/13, existing String ABI 11/11, Stage 7A 23/23. Candidate PE SHA-256 `d165f203c7998103e961ca14856d6926c58e5a8e5ccf3d797edb365646ab9883` (9,728 bytes). This run is preliminary because later commits changed the branch head. Inspect the final exact-head push/PR reports and archives before qualifying B.1.
- **Remaining mandatory gates:** B.2 separate compiler-owned nonleaf callback; B.3 callback/helper preservation; B.4 six-argument quarantined API callsite and 48-byte frame; B.5 ownership/.pdata/.xdata; B.6 independent raw-PE verifier/adversarial corpus; B.7 live Windows dispatcher observation; B.8 same-head push/PR and artifact SHA-256 inspection.
- **No successor release:** aggregate B remains OPEN; C3.2.2-C remains BLOCKED. RtlUnwindEx, CONTEXT mutation, transfer, catch landing, cleanup, exception-object lifecycle, CPUID and XGETBV remain disabled/not run.
