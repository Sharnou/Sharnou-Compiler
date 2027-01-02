# AI Issue Register - Sharnou Compiler

**Last reviewed:** 2027-01-02
**Live session tracker:** [Issue #8 - AI Development Plan and Live Session State](https://github.com/Sharnou/Sharnou-Compiler/issues/8)

This register separates active blockers from historical findings. Do not close an issue or mark a risk resolved without the stated evidence.

## Active blockers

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


## 2026-12-03 - Default workflow encoding-gate regression

- Current default HEAD: 0204cdb41d9b5c05e8cb413c9b36c843b21d9d24.
- Windows push run 46828885142 failed in the legacy inline source-encoding step before Stage 7A; native compiler tests were skipped. The check rejects all bytes above 0x7F and failed on Docs/AI-SESSION-STATE.md. This conflicts with AI_START_HERE.md, which permits valid UTF-8 without BOM.
- Classification: BLOCKED / workflow-policy mismatch; not a compiler failure. Exit code 1; Stage 7A NOT RUN. Preserve the prior exact-head 23/23 run 46366900353 and PR #6 83/83 run 44700641397 as separate historical evidence.
- Required bounded repair: isolated workflow change to invoke the strict UTF-8/no-BOM validator, reject malformed UTF-8/BOM/NUL, and keep compiler tests gated on validator success. No default-branch workflow write is authorized by the status-only exception.


## 2026-12-22 - Blocker B3: Stage 7A UTF-8 source-encoding gate

**Disposition: WINDOWS CI PASS on an isolated Draft PR; owner review pending.**

- Starting default HEAD: `e36b93b0affd090a75eb70e1aa9c03e976895523`.
- Fresh branch: `fix/stage7a-utf8-encoding-gate-20261222`.
- Exact implementation/test commit: `a0c62c15b14c778ccf55106c3ad512635a883620`.
- PR #270: OPEN / DRAFT / UNMERGED, targeting `Sharnou-Compiler`.
- The preflight found an older validator on PR #128's decoder branch, but that branch is highly divergent (589 ahead / 11 behind this base) and includes extensive unrelated work. It was not used as the B3 implementation base. No dedicated B3 branch or PR existed.
- Added `Tests/Test-SourceEncoding.ps1`. It checks Git-tracked text/source files with a strict UTF-8 decoder, rejects UTF-8 BOM, malformed UTF-8 and all NUL bytes, accepts valid multi-byte UTF-8, and preserves strict ASCII rules for manifest/schema/hash/Base64 paths.
- Validator self-tests: **6/6 PASS**. Repository scan: **31 tracked text/source files**, zero encoding violations.
- Workflow changed to `runs-on: windows-2022`; the required steps are explicitly named `Verify source encoding` and `Execute Stage 7A`.
- Exact Windows Server 2022 run [51179784373](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51179784373), head `a0c62c15b14c778ccf55106c3ad512635a883620`: both required steps SUCCESS; Stage 7A **23 passed / 0 failed / 23 total** (8 positive, 12 negative, 3 instruction checks); workflow job SUCCESS. The raw job log was retrieved and inspected.
- Changed paths only: `Tests/Test-SourceEncoding.ps1` and `.github/workflows/stage7a-control-flow.yml`. Compiler source and the existing 7A suite were left unchanged.
- Keep PR #270 Draft and unmerged. Do not mark Issue #10 user-local acceptance, the 83-case baseline, or ABI acceptance complete from this result.


## 2026-12-22 - Blocker B1: M1-M6 83-case provenance reconciliation (stacked on B3)

**Disposition: WINDOWS CI PASS on isolated Draft PR #271; review and owner acceptance remain pending.**

### Identity and provenance
- Branch: `fix/m6-83case-baseline-reconcile-20261222`.
- Exact B3 parent: `c2c17a1a459455d78e6784c365f9de904aa2a7c1`.
- Initial implementation commit: `b9ced10f91b50bfcf3d40daaac22405e68f15414`.
- Draft PR: [#271](https://github.com/Sharnou/Sharnou-Compiler/pull/271), targeting `fix/stage7a-utf8-encoding-gate-20261222`; OPEN / DRAFT / UNMERGED.
- PR #6 and PR #11 each contain the same five original baseline blobs; those five Git blob SHAs were compared and found byte-identical. No change was made to either PR.
- Original M1-M6 ZIP SHA-256: `0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164`; 95,939 bytes, 126 archive entries and 125 regular members.
- Original `SHA256SUMS.txt` SHA-256: `61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9`. The prior Windows archive audit [46655599487](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46655599487) verified 125/125 sidecar rows, with zero malformed, duplicate, missing, unlisted or mismatched files. Its audit ZIP SHA-256 is `b731a1fa6a246e7b9b772d58425d4d0fddea1b5c0bdf7957fea88df04412a89b`.
- Frozen compressed payload SHA-256: `3dd1d7417874159c0bc625edbbc1e8cee1ae7d8a6ea42f30b4dd80ba92102748`, compressed length 15,129 bytes, 88 restored member entries.
- Manifest embeds the 125-row original-vs-Fix1 SHA-256 digest table. Its canonical TSV serialization hash is `aae5a311dc096e9f7ad65cb9a9a43dea6d19f164eeeacd67737ebf30b58c9858`. Exactly one of those 125 archive members differs in the Fix1 reconstruction: `Stage0/SharnouCompiler.ps1`, original SHA-256 `ddd8ba8a0d791c0562c0f0425342451457bbb2fe9cb2cc097436065becd258e9`, Fix1 SHA-256 `3fc07abc876686820569a30b078a57dc34638a505a9df8f2232114ad07cd9d13`. The transform module SHA-256 is `f3405c791f08881b0f59a342f097f58ae883c2c598ef14f435415b96a026304b`.
- The 88 payload members do not include the transformed compiler. The runner checks every restored payload member against its embedded member hash, its original sidecar digest snapshot, and its Fix1 digest snapshot. The Fix1 compiler remains a separately evidenced candidate; it was not copied onto this branch and is not the compiler used by this current-branch replay.
- E3.2 Fix1 replay artifact ID `15491759940`, ZIP SHA-256 `338b67c6c865699b157fa7131b2459398f946769a783699d88efe823e267723a`; that historical Fix1 replay also reported 83/83, but is separate from current-branch CI.
- PR #11's current `StdLib/Graphics.sharnou` is a current intrinsic adapter, not the archived original file. The manifest records this override separately; runner logs its live hash.

### Runner hardening and exact-head Windows execution
- `Tests/BaselineM6/Test-Milestone6Baseline.ps1` now enforces strict UTF-8/no-BOM/NUL checks, strict ASCII for manifest and Base64 sidecar policy, validates all 125 digest-table rows and the table self-hash, rejects duplicate/case-colliding or unsafe paths, restores into a unique temporary directory with containment checks, and verifies all 88 payload members against both digest snapshots.
- The archived Stage 2 script and fixture remain unchanged. Only the uniquely isolated temporary harness adapts the historical negative `if` expectation to the now-supported Stage 7A behavior.
- Workflow `milestone6-baseline.yml` now uses `windows-2022` and runs the shared B3 encoding validator before the baseline runner. The Stage 7A workflow also listens to this stacked branch. No compiler source or PE verifier was changed.
- Push baseline run [51182319570](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51182319570), exact head `b9ced10f91b50bfcf3d40daaac22405e68f15414`: Windows Server 2022 / `windows-2022`; source encoding 6/6; 36 tracked text/source files valid UTF-8 without BOM/NUL; 2 strict-ASCII files; original/Fix1 provenance 125/125; restored payload 88/88; Stage 2 25/25, Stage 4 20/20, PE verifier 4/4, Stage 5 25/25, Stage 6 9/9; aggregate **83/83 PASS**. Job `windows-m6-83` SUCCESS.
- Push Stage 7A run [51182319746](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51182319746), same exact head: Windows Server 2022 / `windows-2022`; encoding 6/6; Stage 7A **23/23 PASS**. Job `windows-stage7a` SUCCESS.
- Both same-head pull-request runs also completed successfully: baseline [51182410492](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51182410492), Stage 7A [51182410457](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51182410457). Both were Windows Server 2022 and report the same totals.
- The aggregate functional regression coverage is **106/106** (83 M1-M6 + 23 Stage 7A); the encoding validator adds six independent meta-tests (6/6).
- Live tool identities from the run: current Stage 0 compiler SHA-256 `f1cb1ea2920c62c781f317b52ba281c2a7df72f626638a4aab71ff8d2dd47ead`; PE verifier SHA-256 `8efec55da3a1614f30272227f8d8158710337cb06148fb7f98b8fa2ff013a3de`; current Graphics adapter SHA-256 `17872e2504b92f567c6f4d06da142acd8fa6e6c76d7aa385d4a51a1e655cc672`.
- GitHub's artifact listing for the new baseline run has no separately uploaded run artifact; raw Actions job logs were retrieved and inspected. The provenance audit and Fix1 candidate artifact ZIPs above are retained by their listed artifact IDs and SHA-256 values.

**Boundary:** this is exact-head Windows CI evidence for an isolated Draft PR, not owner acceptance, default integration, PR #271 merge, B3 PR #270 merge, user-local acceptance, ABI acceptance, or authorization to begin Milestone 7B implementation. Keep Issues #8 and #9 open.


## 2026-12-22 - Blocker B2: Windows x64 ABI / stack probe / unwind metadata

**Candidate disposition: WINDOWS CI PASS on exact code-bearing head `060ab30102c70755db5ae1ed41716b407813a0a5`; PR #272 remains OPEN / DRAFT / UNMERGED.**

- Stacked on B1 branch `fix/m6-83case-baseline-reconcile-20261222` at exact parent `00762d4eaa4d3754160ad9dc942d3e64dc00c87a`.
- Integrated the private page-by-page stack-probe helper before fixed frame allocation, `.pdata` `RUNTIME_FUNCTION` records, `.xdata` Version 1 `UNWIND_INFO`, six-section PE verification, and runtime ABI/planner suites. No A4 C4/COM code was transplanted.
- Exact-head push runs: [M1-M6 + ABI 51192496352](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51192496352), [Stage 7A 51192496308](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51192496308). Exact-head PR runs: [M1-M6 + ABI 51192503404](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51192503404), [Stage 7A 51192503449](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51192503449). All four completed SUCCESS on Windows Server 2022.
- Totals: source encoding 6/6; 41 tracked files UTF-8/no-BOM/NUL clean and 2 strict-ASCII files; M1-M6 83/83; stack probe/unwind 6/6; RBX/nonvolatile runtime ABI 24/24; typed Win64 planner 61/61; Stage 7A 23/23. Functional total **197/197**, plus encoding meta-tests **6/6**.
- Push evidence artifact [17605070097](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51192496352/artifacts/17605070097): 58,985 bytes; ZIP SHA-256 `0159008721ec1e7926c23529e946b0a00ba277ec0ac1fa1a02cf86a21a04acb9`. It contains `StackProbeMultiPage.exe` SHA-256 `31bc6bb69c8aa34727dee49b55f63226ddc9d1e2d00f19ac1368ac528dc396b2` and `RuntimeABICalls.exe` SHA-256 `5632dc8b55d8fa467914d1b707e7002fe20fe11a93f110917770f28e9625bfda`. Both independently inspected as AMD64 PE32+ with six sections and populated exception directories.
- Compiler SHA-256 `21b6ab67801e1fb2ea9fadac3337f88e13eac954694664aaf0642670cad2b8b6`; PE verifier SHA-256 `048f7f102e796b5b52f8e7ce11cef88922e095a5dd34d2c75fe35f0b07f321b4`.
- Scope limits: no OS `RtlLookupFunctionEntry`/`RtlVirtualUnwind` unwind-walk runtime test; no complete declarative imported-API signature-to-codegen pipeline; no owner acceptance or default-branch integration. Keep Issue #1 OPEN and do not promote B2 from CI alone.


## 2026-12-22 - Milestone 7B Boolean / short-circuit / loop-control candidate

**Candidate disposition: WINDOWS CI PASS on exact code-bearing head `e40b0e053cd598ea72473f5bc90bd50ec9f71490`; pending owner acceptance.**

- Fresh branch `milestone-7b-boolean-control-flow-20261223` is stacked on B2 branch `fix/win64-abi-unwind-stackprobe-20261222` at exact base `b7838c649e867f8580b5b11f63af9d3828651be6`.
- Draft PR [#273](https://github.com/Sharnou/Sharnou-Compiler/pull/273) targets B2. The stale PR #5 was inspected for reference only; no blind copy/merge was used. Default branch and PRs #270/#271/#272 were left untouched.
- Implementation adds strict Boolean literals/typing, precedence-aware `!`/`&&`/`||`, runtime short-circuiting, innermost `break`/`continue`, nested Integer returns via a shared epilogue, and fail-closed Boolean parameter/return handling at the Win64 ABI boundary.
- Added 20 standalone examples and exactly 39 tests (20 positive runtime, 15 negative diagnostic/ABI, 4 decoded rel32 destination checks).
- Exact-head Windows Server 2022 push runs: full baseline + ABI + Stage 7A/7B [51197179830](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51197179830), Stage 7A/7B entry [51197179947](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51197179947).
- Exact-head PR runs: full baseline + ABI + Stage 7A/7B [51197196627](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51197196627), Stage 7A/7B entry [51197196506](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51197196506). All four runs completed SUCCESS.
- Results: encoding 6/6; 62 tracked text/source files UTF-8/no-BOM/NUL clean; M1-M6 83/83; stack probe/unwind 6/6; runtime Win64 ABI 24/24; typed ABI planner 61/61; Stage 7A 23/23; Stage 7B 39/39. Functional total **236/236**, plus encoding meta-tests 6/6.
- Push Stage 7B artifact [17605148490](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51197179830/artifacts/17605148490), 6,748 bytes, ZIP SHA-256 `8cb2c76b89794984af6ed5a29d913859b7d051c4f004c52382fc9b2bedbad68b`. PR equivalent artifact [17607205190](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51197196627/artifacts/17607205190) has the same five executable payload hashes and JSON test manifest, ZIP SHA-256 `273f3247974c033cc2f6338b6e0a8232e30bb748bbc1ff784a33f3ca7cf887c3`. All five PE files were independently inspected as AMD64 PE32+ with six sections and populated exception directories.
- Push Win64 artifact [17606222916](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51197179830/artifacts/17606222916): 59,003 bytes, SHA-256 `fef88462392a73dadfe9594188d1542accc17f232890c56680494e571f03151e`. PR artifact [17606291552](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51197196627/artifacts/17606291552): 59,003 bytes, SHA-256 `aed849c7880751293b05da2c961bf9bb6f0633f70359ac5b0eef2a21cb4228b0`. Both contain byte-identical StackProbeMultiPage and RuntimeABICalls executables.
- Known boundary: no OS `RtlLookupFunctionEntry`/`RtlVirtualUnwind` qualification; Boolean ABI parameters/returns remain intentionally rejected; no owner acceptance or default integration. Keep issue open and PR #273 Draft/unmerged.


## Owner-reported local Windows verification — Milestone 7B — 2026-12-23

**Evidence classification: USER-REPORTED WINDOWS PASS (owner report; not independently executed by this session).**

The owner reports a local Windows verification pass at exact branch head `milestone-7b-boolean-control-flow-20261223` / `e79f298db8a0782b608614a3faf6e61874ed6005`:

- Stage 7A: **23/23 PASS**.
- Stage 7B: **39/39 PASS**.
- Combined Stage 7A + Stage 7B: **62/62 PASS**.
- PE inspection: AMD64 PE32+ with six sections (`.text`, `.rdata`, `.idata`, `.reloc`, `.pdata`, `.xdata`); x64 unwind metadata and stack probing verified.

This report is retained separately from the exact-head Windows Server 2022 CI evidence. It is not an owner acceptance, merge, or promotion disposition. The source branch and PR #273 remain unchanged.


## Milestone 7C execution status — 2026-12-23

**Disposition: IMPLEMENTATION QUALIFIED ON EXACT HEAD `53ece2635e116d9c08770a25e1811f7a07629f7a`; PR #274 OPEN / DRAFT / UNMERGED; OWNER ACCEPTANCE PENDING.**

The isolated branch `milestone-7c-explicit-primitives-20261223` is stacked on the Milestone 7B branch at `e79f298db8a0782b608614a3faf6e61874ed6005`. PR [#274](https://github.com/Sharnou/Sharnou-Compiler/pull/274) already exists and targets that B7 branch. Its head is this 7C branch; it remains Draft and unmerged. The verified implementation covers explicit primitive widths and casts, typed internal Boolean signatures, Byte[]/Int64[] allocation and indexing, strings, and Win32 command-line/file I/O.

The initial Windows failure on `c532f4f174bb969e644023bdbb3cb0053ba9f192` (run [51204761187](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51204761187)) was fully investigated. Five failed outputs all traced to `Emit-PrintInteger` overwriting the live RAX value while setting the sign flag via EAX. Commit `25e659f4b2aeda26f08b855afa3938985b2f4d80` writes the sign flag directly to its frame slot and preserves the Int64 magnitude. A separate checked-cast defect was corrected at `282acf51f67f49e0333d61a6b603b32a9f960476`: representability guards now run only when narrowing is required, and unsigned upper-exclusive comparisons correctly use unsigned condition codes. The boundary fixture was expanded to assert Int64.MaxValue, Int64.MinValue, -1, and 0; the expected-output assertion was corrected to match those four required values, not weakened. Expected non-zero runtime-failure probes reset the enclosing PowerShell native exit status only after exit code 1 is asserted.

All four exact-head Windows Server 2022 runs on `53ece2635e116d9c08770a25e1811f7a07629f7a` completed SUCCESS. The final requalification record below supersedes the earlier code-head record. This remains a candidate CI qualification, not owner acceptance, merge, promotion, or release. Milestones 7D–7F remain BLOCKED pending owner review and explicit acceptance of 7C.

## Milestone 7C earlier code-bearing HEAD qualification record (superseded by the final-head record below) - 2026-12-23

**Historical code-bearing-head record: Windows Server 2022 CI PASS on `a4dc700d88952c4bac1740d536a3296c34320291`. This record is retained for provenance; exact-head qualification on `53ece2635e116d9c08770a25e1811f7a07629f7a` is recorded in the session state.**

- Branch: `milestone-7c-explicit-primitives-20261223`.
- Required base: Milestone 7B `milestone-7b-boolean-control-flow-20261223` at `e79f298db8a0782b608614a3faf6e61874ed6005`.
- Draft PR: [#274](https://github.com/Sharnou/Sharnou-Compiler/pull/274), targeting that exact B7 base.
- The stale 7C reference branch was inspected only. No blind transplant was used.
- The final signed-Int64 test covers `Int64.MaxValue`, `Int64.MinValue`, `-1`, and `0`. Checked narrowing still fails closed at runtime; width conversions and ABI transfers are separately exercised. The previous failure caused by treating the signed upper-exclusive `2^63` bound as a signed comparison was fixed in the representability-aware cast emitter. The final mismatch in the four-value fixture was corrected in the test's expected-output assertion, not by weakening the assertion.
- The Stage 7C suite executes primitive widths, UInt64 maximum, checked/truncating casts, Int64 arithmetic, register and fifth stack arguments/returns, signed/unsigned comparisons, Byte[] and Int64[] heap arrays, bounds checks, string concatenation/indexing/character extraction/substrings, Win32 file read/write round-trip, GetCommandLineA, source-located rejections, runtime guard failures, and PE/machine-code checks.

### Exact-head Windows Server 2022 workflows

All four workflows completed **SUCCESS** on the exact implementation head `a4dc700d88952c4bac1740d536a3296c34320291`:

- Push Stage 7A / 7B / 7C combined entry workflow: [51207266690](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51207266690).
- Push full M1-M6 + Win64 ABI + Stage 7A / 7B / 7C workflow: [51207266630](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51207266630).
- Pull-request Stage 7A / 7B / 7C combined entry workflow: [51207275785](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51207275785).
- Pull-request full M1-M6 + Win64 ABI + Stage 7A / 7B / 7C workflow: [51207275794](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51207275794).

The pull-request runs identify PR #274's head as the same exact branch SHA `a4dc700d88952c4bac1740d536a3296c34320291` and base as `e79f298db8a0782b608614a3faf6e61874ed6005`.

### Exact test totals

- Source encoding: **6/6** independent validator self-tests; **81 tracked repository text/source files** valid UTF-8 without BOM and with zero NUL bytes.
- Frozen M1-M6 baseline: **83/83** (Stage 2 25, Stage 4 20, PE verifier 4, Stage 5 25, Stage 6 9).
- Stack probe and unwind metadata: **6/6**.
- RBX/nonvolatile Win64 runtime ABI: **24/24**.
- Typed Win64 ABI planner: **61/61**.
- Combined Win64 ABI qualification: **91/91** (6 + 24 + 61).
- Stage 7A: **23/23**.
- Stage 7B: **39/39**.
- Stage 7C: **26/26**.
- Functional regression checks: **262/262** (83 + 91 + 23 + 39 + 26). Encoding meta-tests are separate: **6/6**. Total reported check records: **268/268**.

### Downloaded artifact archives and SHA-256

The following raw Actions artifacts were downloaded and independently inspected.

Push artifacts from run `51207266630`:
- [Win64 ABI PE evidence, artifact 17608574359](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51207266630/artifacts/17608574359), 59,196 bytes; ZIP SHA-256 `31f2d25d6c9ae00fec5322f85d8bebef4d7f450350016bc887897898e4bd6107`.
- [Stage 7B branch evidence, artifact 17611070279](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51207266630/artifacts/17611070279), 7,170 bytes; ZIP SHA-256 `0c97d1cb641079d64b32918d7a3caafc55e376f5cad47a0042a574c7cefa9fed`.
- [Stage 7C primitive evidence, artifact 17610167130](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51207266630/artifacts/17610167130), 24,895 bytes; ZIP SHA-256 `1c475f182177431d29eee3d112d462680cf048d8f1ae4606836752b0b7a4abe1`.

Pull-request artifacts from run `51207275794`:
- [Win64 ABI PE evidence, artifact 17610231698](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51207275794/artifacts/17610231698), 59,196 bytes; ZIP SHA-256 `81ce7ea3790a1d1a24850d15e3eed6dcc806ae506aaf835c63536f474646226e`.
- [Stage 7B branch evidence, artifact 17609408175](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51207275794/artifacts/17609408175), 7,170 bytes; ZIP SHA-256 `a6b7940649301bf4d8dcd6cbe68c1b80753e3d059a0a32f33dc52a7b3298a7a1`.
- [Stage 7C primitive evidence, artifact 17608254966](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51207275794/artifacts/17608254966), 24,895 bytes; ZIP SHA-256 `f6472a1a4cb91d098191cea3b13b1683a97d6887c0e8ebf21624c4e6b9730b3d`.

The push and PR artifact ZIP wrappers have different hashes, but every corresponding executable/manifest/text payload compared byte-identical.

### Individually inspected executable SHA-256

Stage 7C generated PE files (push and PR payload hashes identical):
- `positive-01.exe` (signed widths): `66bd8dd6d3ada248479d0070d9d99c14b61f274b5a39634dd1f2cf736acc0fcb`.
- `positive-02.exe` (unsigned widths): `45bd6d9e3a21283201d46d7d5d79deb9cb56bd0ad5e438b31928a2b3e6ad5c11`.
- `positive-03.exe` (Int64 boundaries): `dee1b5531c05806bea5f85f8c3582752dc50dfec6e33ee4234484ea1d40b61d5`.
- `positive-04.exe` (UInt64 maximum): `829b26bb2373cc6090a6abc05a6d09709e082e2676907bdca253f1fee9b9a5e6`.
- `positive-05.exe` (checked/truncating casts): `c388f7ef6163667d364204f25814e66ccfc5a9b4a845ba805fe62fa59be5bdef`.
- `positive-06.exe` (Int64 arithmetic): `3be10b40eaec587634eb40e126fbe5064d714dfd443cb1feb7f27a4ec3ae20fa`.
- `positive-07.exe` (64-bit register argument/return): `2a9303c43221d35f82e6401f03d60f5d8cd993ebb8ce81c4512d66e0ba2947a7`.
- `positive-08.exe` (64-bit fifth stack argument): `9ad1c81a5f95f3f04ed5c50fb7beb4c16d9588429646c7c210339d71d2c8574c`.
- `positive-09.exe` (signed/unsigned comparisons): `c407e99b0d0d1419f9c876535f255777784013da15c5e4bb5fffe0efbea0882b`.
- `positive-10.exe` (Byte[]): `e525b10ff014601a9343195c5e09447e3e0390d7a6d98e9be72cb9238660c843`.
- `positive-11.exe` (Int64[]): `638ad0cb807b8c3eab15edfa3ebd18aea1820c5a1bd42c27d2786e8496072ba6`.
- `positive-12.exe` (string operations): `a05295b487c09319a8d650309b4b9307f4d99cd4463cbe071da6b3e97ac5c925`.
- `positive-13.exe` (Win32 file round-trip): `d0d0d505ac36048865df1ebdaace129e59ac1cfbad073163ecdb1cbf6bb88b1c`.
- `positive-14.exe` (GetCommandLineA): `815df703d2da1a857de477d433fd0af0fa1989516cf89f449c49cb472dd13943`.
- `runtime-fail-01.exe` (checked narrowing guard): `c2743cb4c6c29138e910509ae601a83aa36c55f11e4e5b3f31c0566601257fcd`.
- `runtime-fail-02.exe` (array bounds guard): `b3ce12908bf8d603374e770816bff1faf731bef5dbdcfb364cb13e4cc09da40c`.
- `pe-machine-code-probe.exe`: `829b26bb2373cc6090a6abc05a6d09709e082e2676907bdca253f1fee9b9a5e6`.

Stage 7B branch-destination PE files:
- `05-AndSkipRight.exe`: `eb0802a5f0e933243234b8256452fb939178fafe3686bcba13c77129e9d59985`.
- `07-OrSkipRight.exe`: `677703a323d54bf8a03295325b6e88942ce8f1cf3e291294bf1f795116a144f1`.
- `12-BreakSingleLoop.exe`: `c9c0c2d89afb3bc6709f7eae385dee6338839b1f12cd75e1883986d2db5f9dca`.
- `13-ContinueSingleLoop.exe`: `591045371c9469835ba611b0917b7b96fa1debba4b446acd2ba464ba8f809ab3`.
- `19-ReturnInsideNestedBlock.exe`: `48941ba38ed23d03189f26886b97824828e692f358af1beacdc99ec6b917266a`.

Win64 ABI and stack-probe PE files:
- `RuntimeABICalls.exe`: `6cc57871c3b500645b4e6451d99e4b5985b88318711c3fe59d81478681aedf27`.
- `StackProbeMultiPage.exe`: `06c0d7ee0cd279483be5ab4520c8b935015e50e6a22b4faeae4eb6a14ef7c873`.

### Independent PE inspection

All extracted PE executables were independently parsed after download. Each is AMD64 PE32+ and retains exactly `.text`, `.rdata`, `.idata`, `.reloc`, `.pdata`, and `.xdata`. Every inspected image has a populated exception directory, correctly bounded 12-byte `RUNTIME_FUNCTION` rows, and unwind-RVA references into `.xdata`. The full Windows suites also ran `Tools/SharnouPEVerify.ps1` against generated examples and passed its x64 unwind/stack-probe checks.

- `RuntimeABICalls.exe`: exception directory RVA `0x7000`, size 96 (8 runtime-function rows).
- `StackProbeMultiPage.exe`: exception directory RVA `0x32000`, size 24 (2 runtime-function rows).
- Stage 7C samples: exception directory RVA `0x5000`; 12- or 24-byte `.pdata` tables depending on function count.
- Stage 7B samples: exception directory RVA `0x5000`; 12- or 24-byte `.pdata` tables depending on function count.
- Stage 7C JSON manifest records `passed=26`, `failed=0`, `total=26`; Stage 7B JSON records `testCount=39`, `passed=39`, `failed=0`.

### Acceptance boundary

This is the exact implementation-head Windows Server 2022 CI and PE-artifact qualification candidate PASS. It is **not** owner acceptance, default-branch integration, merge/promotion authorization, or authorization to begin Milestone 7D. PR #274 must remain OPEN / DRAFT / UNMERGED pending owner review. The historical deferred entry above is superseded by this exact-head qualification record. Milestones 7D, 7E, and 7F remain blocked until owner review accepts 7C.

## Milestone 7C final exact-head qualification — 2026-12-23

**Exact tested branch HEAD:** `53ece2635e116d9c08770a25e1811f7a07629f7a`. Draft PR [#274](https://github.com/Sharnou/Sharnou-Compiler/pull/274) targets B7 HEAD `e79f298db8a0782b608614a3faf6e61874ed6005` and remains OPEN / DRAFT / UNMERGED. The four exact-head Windows Server 2022 workflows all succeeded: push runs [51208313122](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51208313122) and [51208313139](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51208313139); pull_request runs [51208321386](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51208321386) and [51208321372](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51208321372).

- Encoding: 6/6 self-tests; 81 tracked text/source files strict UTF-8/no-BOM/NUL-clean; 2 manifest/schema/hash/Base64 files strict ASCII.
- M1–M6: 83/83. Win64 ABI: 91/91 (stack/unwind 6 + nonvolatile runtime ABI 24 + typed ABI planner 61). Stage 7A: 23/23. Stage 7B: 39/39. Stage 7C: 26/26. Functional total: 262/262; plus encoding meta-tests 6/6 = 268/268 records.
- Stage 7C raw archive SHA-256: push artifact 17609494001, `839b8b5bc743a299b9643045d930755656c17b60978f71922c9105955cddc0e2`; PR artifact 17609788254, `9536029689ccd7b0a42aae2d829577e1da784bbff6e6a3a5b6222ee3e7e78482`.
- Stage 7B raw archive SHA-256: push artifact 17611360292, `e42f6b202663dfd56f85a243779dd7087462acffae11bce5f2e21a533fb95ccb`; PR artifact 17611002481, `87fbbd4905d9bc3e8de100961e9734d8375bea8ea4c1156775bd3a783ca5e2d7`.
- Win64 ABI raw archive SHA-256: push artifact 17609069268, `1b95a2f070ab9ca85092ffe388570f1901c064108ee6344003351c9da1e4c6d9`; PR artifact 17611336315, `c169abb8cec1d3f003514258a03b0d8fb5b7f72833d06f174e158e529292693b`.

All 17 Stage 7C PE images were raw-parsed as AMD64 PE32+ with the exact six sections and populated exception metadata; the archive manifest records 26/26 and 14 positive executables. Push/PR payloads compare byte-identical. The initial failing run 51204761187 on `c532f4f...` was traced to sign-flag setup clobbering RAX in `Emit-PrintInteger`; the fix preserves the Int64 magnitude. The checked-cast upper-bound bug was separately fixed using representability-aware guards and unsigned condition codes. The complete four-value signed Int64 assertion remains in place; no test was weakened.

**Disposition:** exact-head candidate qualification PASS; owner acceptance remains PENDING. No merge, promotion, release, or default-branch change. PRs #270–#273 remain untouched; PR #274 remains Draft/unmerged; 7D–7F blocked pending owner acceptance.


## Milestone 7C-2A — structs and deterministic field layout (2026-12-23)

- Candidate branch: \`milestone-7c-structs-layout-20261223\`; exact parent/base \`0e30d19c3d11b969d878b93f1183c75b2a7ef0a7\`; code/test head \`01225521241a0aa935c894f6c7c9d3375c823d8a\`; Draft PR #275 targets the 7C explicit-primitives branch and remains OPEN / DRAFT / UNMERGED.
- The implementation adds top-level struct type collection, deterministic natural alignment/field offsets/tail padding, \`sizeof\`/\`offsetof\`, zero-defaulted aggregate literals, local stack storage, nested field reads/writes/copy, by-reference internal parameters, and hidden-sret internal returns. External builtin struct-by-value parameters fail closed.
- Exact source/test identities and five example blobs are captured in the corresponding 7C-2A session-state entry.
- Exact-head Windows Server 2022 workflow results:
  - push full cumulative qualification: run 51227125092 / job 158231182358 SUCCESS.
  - push Stage 7A/B/C: run 51227125125 / job 158231160196 SUCCESS.
  - PR full cumulative qualification: run 51227127716 / job 158231224686 SUCCESS.
  - PR Stage 7A/B/C: run 51227127765 / job 158231169139 SUCCESS.
- Exact counts: encoding 6/6; 86 tracked text/source files UTF-8/no-BOM/no-NUL; 2 strict-ASCII metadata files; M1-M6 83/83; ABI 91/91; Stage 7A 23/23; Stage 7B 39/39; Stage 7C 36/36. Total functional checks 272/272 plus 6/6 encoding meta-tests.
- Push artifact ZIP SHA-256: Stage 7C \`32bae44f62428a9467d1a292282db0ff3fdee21e490f090f7c3ce592f38c81b4\`; ABI \`52b1b1422e06b893af7f763c92d262b01cc41bfc67100f016bac44428ff627e3\`; Stage 7B \`d9946a262336fc4b2bfc510a396f453ec2fdc16cd8734faf409b1079468c4d30\`.
- PR artifact ZIP SHA-256: Stage 7C \`2d3b784b0fbb2bfb10061dbafa4edb924d27680e736dd41d1b288107de4e8053\`; ABI \`f816f8758e629199b167a39fb0f4b4c8e3b5a2abd180a57d0539d640e663297d\`; Stage 7B \`12902dca6a1fb458b54c37a0c8f8825d500d3a82d4c2ce5ba3dfecad6acf168a\`. Push/PR ZIP members have matching names and byte-identical file payloads.
- Independent raw PE audit: 22 Stage 7C + 2 ABI + 5 Stage 7B images; all AMD64 PE32+ with exact six sections; RUNTIME_FUNCTION ranges mapped into .text, unwind data into .xdata, exception directory in .pdata, and import descriptors present in .idata.
- Stage 7C adds 5 positive examples/cases and 5 source-located negative cases (recursive struct, duplicate field, unknown field, field type mismatch, external/native ABI struct rejection). Stage 7C manifest reports 36/36.
- **Disposition: 7C-2A technical CI/output qualification PASS on code/test head; owner acceptance pending.** PR #275 remains draft/unmerged. This does not close full Milestone 7C; pointers, slices and ownership/lifetime work remain outstanding. No 7D implementation is authorized by this candidate pass.
- Final documentation-bearing HEAD requalification is a separate gate; final run IDs and final artifact digests are added to Issue #8 when known. Default branch and PRs #270–#274 remain untouched.


## Milestone 7C-2B — typed pointers, checked slices and ownership/lifetime (2026-12-23)

**Technical qualification: PASS on code/test head `117b7231710ff7b509d1b21c6979e3aead6cb412`. Owner acceptance: PENDING. PR #276 remains OPEN / DRAFT / UNMERGED.**

- Branch `milestone-7c-pointers-slices-ownership-20261223` and PR #276 were already present at session start; candidate retained, not recreated/replaced. Compare confirms exact merge-base `53e8d29490b942f9cb27bb3352932f66eee1f1bd`, zero behind. Code/test head before workflow-only exact checkout hardening: `9a2c8c4b9b9a9672254f6c9c4a881762ee385a5d`. Final tested exact source SHA: `117b7231710ff7b509d1b21c6979e3aead6cb412`.
- Implemented typed Ptr for supported primitive/struct pointees, lvalue address-of, checked read/write dereference, null guards (exit 1), struct pointer fields, typed null, and pointer arithmetic rejection. Implemented fat Slice descriptors, heap Byte/UInt8 and Int64 source arrays, range/factory/nested slicing, len and bounds-checked indexing (exit 1). Lexical escape checks cover stack locals and inner blocks; owned-buffer moves are tracked and use-after-move plus mutation/move during a live pointer/slice borrow are rejected.
- Current boundaries: slices only over Byte/UInt8 and Int64 arrays; pointer/slice descriptors remain internal Sharnou-call-convention values and are not supported across external/native Win64 builtin ABI. Raw pointer arithmetic is rejected; no pinning contract is claimed.
- Standalone additions: `31-TypedPointerBoolean.sharnou`, `32-StructFieldPointer.sharnou`, `33-HeapArrayPointerBorrow.sharnou`; five negative runtime fixtures `34`–`38` cover negative start/end, reversed range, negative index, and null pointer write.
- Stage 7C: **70/70** = 29 positive runtime + 26 source-located compile rejection + 10 fail-closed runtime + 5 PE/machine-code/verifier assertions. Negative compile harness requires exact line/column and zero output executable. Stage 7C manifest is `sharnou.stage7c.pointer-slice-ownership.v1`, 70 passed/0 failed; all 29 positive executable hashes matched when recomputed from raw ZIP bytes.
- Final exact-source Windows Server 2022 workflows, each success and each with exact checkout SHA verification:
  - Push Stage 7A: run 51238845858 / job 158270055669.
  - Push full M1–M6/Win64 ABI/7A/7B/7C: run 51238845931 / job 158270116177.
  - PR Stage 7A: run 51238855432 / job 158270087049.
  - PR full M1–M6/Win64 ABI/7A/7B/7C: run 51238855449 / job 158270150711.
- Full workflow totals: source encoding 6/6 (104 tracked text/source files clean); M1–M6 83/83; stack/unwind 6/6; RBX/nonvolatile ABI 24/24; typed ABI planner 61/61; Stage 7A 23/23; Stage 7B 39/39; Stage 7C 70/70. Functional/regression subtotal **306/306**, plus 6/6 encoding meta-tests = **312/312** records.
- Raw push artifacts: Win64 ABI ID 17624185402, 59,196 B, SHA-256 `e52f5f478fecf7ba8db0a44d1227f498cd8eee9bae4a6e565cdb1588b1872561`; Stage 7C ID 17623473614, 64,319 B, SHA-256 `482078a3aec8f14813674003add498209f0f8edcd3f50ee869426a75521206db`; Stage 7B ID 17622993251, 7,170 B, SHA-256 `eacdad5e589c35d0c16789487d41abe3c564a50b914b3d5c9fb8d096cccdb552`.
- Raw PR artifacts: Win64 ABI ID 17623217230, 59,196 B, SHA-256 `6e094ba21eb454b72bf96eecb291a01321504225540fba9e307e5256154b852f`; Stage 7C ID 17623731129, 64,319 B, SHA-256 `223372c0750764379f449a3cb0633f7ba7bfa67c5a9e125303fb605220a91328`; Stage 7B ID 17623311922, 7,170 B, SHA-256 `1857b3503f0ffdf0da42e822325c0e5bc5b40b25592db20822ee4413916953fd`.
- Independent raw PE audit parsed 49 files: 42 Stage 7C + 5 Stage 7B + 2 ABI. Every file is AMD64 PE32+ with exact six sections, import directory mapped to .idata, relocation directory mapped to .reloc, populated 12-byte RUNTIME_FUNCTION rows in .pdata, code ranges in .text, and Version 1 unwind-info references in .xdata. Push/PR artifact entries and all corresponding PE payloads are byte-identical.
- Workflows now explicitly checkout `github.event.pull_request.head.sha || github.sha`, verify `git rev-parse HEAD`, and name artifacts using the source head SHA. This corrects synthetic pull-request merge-commit checkout ambiguity observed in the first run set; the final runs above are the qualifying records.
- The compiler preserves the existing six-section AMD64 PE32+ layout, chkstk stack probing, 32-byte shadow store and 16-byte stack alignment. No external compiler/assembler/linker was introduced.

**Disposition: exact-head CI and raw executable evidence PASS; acceptance remains DEFERRED for owner review.** Do not merge/promote or start 7D based solely on candidate qualification. Default branch and PRs #270–#275 remain untouched.



## Increment 7D-1 — Typed CFG IR / pre-codegen verifier (2026-12-23)

- **Candidate:** `milestone-7d-typed-ir-verifier-20261223`; implementation revision `2bee297ae89d98e21e3ca3dafa9350974e82e055`; exact parent `749fb7ab51dbc1f4352376cff3d8bb29c5650951` on `milestone-7c-pointers-slices-ownership-20261223`.
- **PR #277:** OPEN / DRAFT / UNMERGED; target remains the exact 7C-2B branch above.
- `ConvertTo-SharnouIR` produces typed ModuleIR / FunctionIR / BasicBlockIR records with explicit CFG blocks, terminators, `%vN` SSA-style virtual registers, typed frame slots, memory/pointer/field/index operations, guards, calls and epilogue return merges. `-EmitIRPath` serializes the IR; `-VerifyIRJsonPath` injects JSON into the same verifier without codegen.
- Mandatory `Verify-SharnouIR` is called before machine-code buffer initialization and x64 emission. Nine malformed-IR mutations fail closed and assert no EXE is left behind.
- New examples: `Examples/Stage7D/01-NestedControlFlow.sharnou`, `02-StructPointerCalls.sharnou`, `03-SliceTypedCalls.sharnou`. New test: `Tests/Test-Stage7D.ps1`; invoked from `Test.ps1` and both Windows Server 2022 workflows.
- Exact-head workflows on implementation SHA `2bee297ae89d98e21e3ca3dafa9350974e82e055`: push Stage 7A run 51327753609 SUCCESS; PR Stage 7A run 51327764438 SUCCESS; push cumulative M1–M6/ABI/7A–7D run 51327753629 SUCCESS; PR cumulative run 51327764548 SUCCESS.
- Counts: M1–M6 83/83; stack/unwind 6/6; RBX runtime ABI 24/24; typed ABI planner 61/61; Stage 7A 23/23; Stage 7B 39/39; Stage 7C 70/70; Stage 7D 15/15; source encoding 6/6. Functional checks 321/321 + 6 encoding meta-tests = 327/327 across the full cumulative suites.
- Stage 7D push evidence artifact ID 17661170267, ZIP 44,052 bytes, SHA-256 `c3b616ba925ef6114869b4d8c46757d59f3ac965f0f3928223ad62d85d01b69f`. It contains 3 PEs, 3 IR dumps, 9 mutation JSONs, valid injection and manifest (15/15). All three PEs were independently inspected: AMD64 PE32+, exact six sections, populated 12-byte RUNTIME_FUNCTION rows, native runtime outputs and PE verifier pass; EXE hashes match manifest.
- **Architectural boundary:** the current x64 backend still reuses preserved AST instruction-selection actions within IR blocks. CFG and terminators are IR-driven and verification is pre-codegen, but this is not yet per-op typed-IR-native code generation. Keep this limitation visible; it is not qualified by the current tests.
- **Disposition: DEFER / NOT OWNER-ACCEPTED.** Automated technical checks pass on the implementation SHA, but owner acceptance remains pending. Keep PR #277 DRAFT / OPEN / UNMERGED. No merge, promotion, release or default-branch modification. The later explicit owner authorization of 7D-1 supersedes the pre-7D prohibition in the previous 7C-2B entry; it did not authorize acceptance or promotion. See the latest Issue #8 comment for the exact final documentation-bearing head and its own four Windows Server 2022 workflow results.



## Increment 7D-1 — pointer-store null-guard verifier hardening (2026-12-23)

- **Code-bearing head:** `895c49dcbc6062ab6c1d136fe00a76bc1ca097c2`; branch `milestone-7d-typed-ir-verifier-20261223`; parent/base `749fb7ab51dbc1f4352376cff3d8bb29c5650951`.
- A source audit found the pointer `Store` verifier relied on guard metadata. The verifier now proves an actual matching `NullCheck` precedes a dereference-derived store address and recursively traces `FieldAddr` bases. A tenth adversarial mutation removes that `NullCheck` and verifies fail-closed rejection with no EXE.
- Final code-bearing exact-head Windows Server 2022 workflows all passed:
  - Stage 7A–7D push: 51333767533; PR: 51333779254.
  - Cumulative M1–M6/ABI/Stage 7A–7D push: 51333767472; PR: 51333779462.
- Cumulative counts: M1–M6 83/83; stack/unwind 6/6; RBX ABI 24/24; typed ABI planner 61/61; Stage 7A 23/23; Stage 7B 39/39; Stage 7C 70/70; Stage 7D **16/16**; source encoding 6/6 = 322 functional/regression assertions plus 6 encoding checks.
- Push/PR Stage 7D artifacts each contain 18 members (3 PEs, 3 IR dumps, 10 mutations, valid injection, evidence manifest) and report 16/16. Cumulative push artifact ID 17662891983 (47,318 bytes; SHA-256 `121376f5a88f33cc7c39f463e3a8cbfc6f884750698a624ef3a3daf0ce06da52`); PR artifact ID 17661784135 (47,318 bytes; SHA-256 `8e2921d6f4d5eae1e9ec61410b2ad7d37bbc1b5788b8dadb9c068604078c7ec5`). Both archives have identical member names and byte-identical payloads.
- Independently inspected all 3 raw AMD64 PE32+ executables: 6 sections `.text/.rdata/.idata/.reloc/.pdata/.xdata`, populated exception directory and valid .pdata/.xdata references; outputs and executable hashes match the manifest. Native outputs: `33`, `13 / 33 / 13`, and `30 / 2 / 20`.
- **Architecture boundary:** x64 instruction selection still reuses AST actions within IR blocks. This increment qualifies typed CFG lowering and mandatory pre-codegen verification, not a fully instruction-by-instruction IR-native backend.
- **Disposition:** automated technical qualification PASS; owner acceptance PENDING; DEFER / NOT OWNER-ACCEPTED. PR #277 remains OPEN / DRAFT / UNMERGED. No merge, promotion, release, or default-branch modification. Exact final documentation-bearing HEAD and its own four Windows Server 2022 runs are recorded in the latest Issue #8 update.



## Increment 7D-2 — pure IR-native x64 codegen preflight (2026-12-23)

- **Branch:** `milestone-7d-ir-native-codegen-20261223`; exact base `milestone-7d-typed-ir-verifier-20261223` at `23c248dd575bcd12c8018003e638385d59951143`.
- **PR #278:** OPEN / DRAFT / UNMERGED, targeting the exact base above.
- Completed: mandatory five-file preflight from 7D-1 HEAD; created the fresh child branch from the exact SHA; added the child branch to push and pull_request triggers in both Windows Server 2022 workflows; opened Draft PR #278 immediately after the first push.
- The workflow-wiring-only head `90588387745f78508c2191673857ddb43f506059` passed all four Windows Server 2022 events: Stage 7A–7D push 51338620849 / PR 51338628372; cumulative M1–M6/ABI/7A–7D push 51338620851 / PR 51338628373. This verifies the existing regression baseline only; it is not 7D-2 codegen evidence.
- **Implementation blocker:** source inspection confirms `Emit-IRFunction` still iterates `BasicBlockIR.Actions` and calls `Emit-IRAction` / `Emit-Statement`; `CondBr` still calls `Emit-IntegerExpression` on `AstCondition`. `-CompileIRJsonPath` does not exist. The current serialized SharnouIR excludes the AST action and condition fields used by the existing backend. Thus it cannot yet be treated as a lossless, independently compilable backend input.
- A complete migration requires explicit IR semantics for previously implicit frontend behavior, proper short-circuit CFG lowering for logical operators, IR-derived function/struct/frame and ABI setup, and complete native selectors for all verified opcodes plus external/runtime imports. A selector sidecar while normal compilation still dispatches AST actions is not acceptance evidence.
- No compiler source, IR schema, code selector, or Stage 7D test changes are claimed. No `-CompileIRJsonPath` executable was generated or audited. The working tree branch head at this preflight stage remains `90588387745f78508c2191673857ddb43f506059` before these documentation commits.
- **Disposition: DEFER / NOT IMPLEMENTED / NOT OWNER-ACCEPTED.** Keep PR #278 OPEN / DRAFT / UNMERGED. No merge, promotion, release, or default-branch modification. Do not claim pure IR-native codegen until source-free native compilation, full IR selector coverage, expanded tests, final exact-head push/PR Windows CI, and raw PE inspection all pass.

## Increment 7D-2 — SharnouIR v2 metadata foundation status (2026-12-23)

- Branch: milestone-7d-ir-native-codegen-20261223; exact base: 23c248dd575bcd12c8018003e638385d59951143; PR #278 remains OPEN / DRAFT / UNMERGED.
- Code-bearing exact head: 89b5670c373fc7177daee804189307f36807db40. Its four Windows Server 2022 workflows all completed SUCCESS: Stage 7A–7D push 51349125161 / PR 51349136021; cumulative M1–M6 + Win64 ABI + Stage 7A–7D push 51349125054 / PR 51349136391. The cumulative workflow concurrency key now includes github.event_name so push and PR lanes do not cancel one another.
- Delivered partial Phase A foundation: SharnouIR.v2 target descriptor; struct layout / field metadata; string and read-only-data pool; 31 Win64 runtime descriptors; FunctionIR parameter, frame, local, register, BasicBlocks and sret/hidden-result ABI metadata; mandatory verifier checks for those serialized contracts.
- Five positive Stage 7D examples and 20 negative pre-codegen mutation cases are present. Stage 7D reports 28 passed / 0 failed / 28 total in both exact-head Stage 7A jobs and both cumulative M6 jobs.
- Raw Stage 7D artifacts: direct push ID 17669556713 and PR ID 17669413258; cumulative push ID 17669926163 and PR ID 17670461052. Each contains five source-mode PE images, five serialized IR JSON dumps, 20 mutation JSON files, valid injection and evidence manifest. Push/PR artifacts contain byte-identical member payloads.
- Raw PE audit covered 42 Stage 7C PEs, five Stage 7B PEs, five Stage 7D PEs and two Win64 ABI PEs across the cumulative evidence packages. All parsed as AMD64 PE32+ with the expected six sections and populated exception metadata. Stage 7D artifact manifest: 28/28.
- Important incomplete contract: Emit-IRFunction still emits through BasicBlockIR.Actions and Emit-IRAction / Emit-Statement; CondBr still consumes AstCondition through Emit-IntegerExpression. Get-IRDump filters AST properties out but the internal code generator still relies on them. LogicalAnd / LogicalOr remain eager IR operations, not short-circuit CFG edges. The full explicit opcode contract is incomplete. -CompileIRJsonPath does not exist. No source-free IR compile, IR-only PE, or execution-from-JSON test exists.
- The five Stage 7D executables were compiled from .sharnou source through -Source / -EmitIRPath. They are not IR-native outputs. Negative mutations use -VerifyIRJsonPath, not a CompileIR mode.
- The 7D-2 work therefore qualifies a verified IR metadata foundation and the source-mode tests only. It does not qualify lossless semantic lowering or the AST-free x64 backend.
- Disposition: DEFER / PHASE A METADATA FOUNDATION ONLY / PHASE A SEMANTIC LOWERING INCOMPLETE / PHASE B NOT IMPLEMENTED / NOT OWNER-ACCEPTED. Do not merge, promote or release. Keep PR #278 draft and open; no default-branch or PR #270–#277 modifications.
- The session-state record contains the detailed artifact hashes, exact job IDs, PE audit and source/backend boundary. The latest Issue #8 comment will record the final documentation-bearing head and its exact-head four-workflow rerun results.


## Increment 7D-2 — exact-head branch and artifact revalidation (2026-12-23)

- Live branch `milestone-7d-ir-native-codegen-20261223` is at `b6bc8bb69392f359f5088f0d90875f471e036ca5`, not the user-supplied earlier SHA `658d201be30c17cbc50d2d6d082d7ea5ce02199a`. No force update/reset was made.
- PR #278 remains OPEN / DRAFT / UNMERGED on the exact 7D-1 base.
- Four Windows Server 2022 runs checked out and explicitly verified `b6bc8bb69392f359f5088f0d90875f471e036ca5`, all SUCCESS: Stage 7A–7D push 51352420366 (job 158651200337); PR 51352451013 (job 158651300171); cumulative M1–M6/stack-unwind/Win64 ABI/7A–7D push 51352420250 (job 158651200853); PR 51352450930 (job 158651300662).
- Cumulative totals: M1–M6 83/83; stack/unwind 6/6; RBX ABI 24/24; typed ABI planner 61/61; 7A 23/23; 7B 39/39; 7C 70/70; 7D 28/28; encoding 6/6 — 334 functional/regression checks plus six encoding checks.
- Stage 7D push artifact 17671850325: 199,606 B, ZIP SHA-256 `21be009a09824103a8efb36e7e9ee49afba9a4d25f760e73c5511e4a370d310c`. PR artifact 17670604840: 199,606 B, ZIP SHA-256 `930401ef5c2666d6ef3b2a814d48a47ecb580224a1ff96fbd282e8c508bd367e`. Both archives contain 32 members with byte-identical contents. Manifest 28/28; five PE hashes and five IR JSON hashes match.
- Independently parsed all five raw PEs: AMD64 PE32+, exact six sections `.text/.rdata/.idata/.reloc/.pdata/.xdata`; imports, relocations and exception directory map to their intended sections; .pdata code ranges and .xdata unwind records are structurally mapped. Repository PE verifier passes. Outputs were `33`, `13\n33\n13`, `30\n2\n20`, `IR-native`, and `17\n29`.
- **Not qualified:** these PEs were built from source, not serialized IR. The negative mutations run via verifier-only `-VerifyIRJsonPath`; no JSON-only PE is emitted. The current emitter still replays `Actions` and `AstCondition`; eager logical op lowering remains; the compiler has no `-CompileIRJsonPath`.
- **Disposition: DEFER / NOT OWNER-ACCEPTED.** Current output evidence qualifies only the source compiler and SharnouIR.v2 metadata/verifier foundation. Phase A semantic lowering and Phase B are incomplete. Keep PR #278 OPEN / DRAFT / UNMERGED; no successor milestone, merge, promotion or release.


## Increment 7D-2A — typed short-circuit IR and source-free IR-to-PE (2026-12-23)

**Code/test head:** `3e9038181b05ef0e0ff595d5513f4c0ff26c81f3`. **Technical qualification:** PASS for the Stage 7D fixture scope. **Owner acceptance:** PENDING. PR #278 remains OPEN / DRAFT / UNMERGED.

- Implemented CFG short-circuit lowering for `&&` / `||`; `if` / `while` conditional terminators use typed Boolean `%vN` registers; eager logical opcodes are rejected by the verifier.
- Audited all five serialized IR JSONs recursively: zero `Actions` and zero `AstCondition` properties. Every `CondBr` in those JSONs has a Boolean `Reg` `%vN` condition.
- Added `-CompileIRJsonPath` / `-OutputExe`, mandatory `Verify-SharnouIR` before PE code emission, and a dedicated IR-only selector. Source compilation retains its existing code-generation path.
- Five separate child-process JSON-only compilation tests run without a source file and compare exact outputs: `33`; `13\n33\n13`; `30\n2\n20`; `IR-native`; `17\n29`. Every IR executable is PE-verified and executes successfully.
- Twenty malformed IR cases go through `-CompileIRJsonPath`; each is rejected with nonzero child exit, diagnostic, and no output EXE. Stage 7D: **34/34**.
- Four exact-head Windows Server 2022 workflows all SUCCESS at `3e9038181b05ef0e0ff595d5513f4c0ff26c81f3`: Stage push 51370414759 / job 158713508032; Stage PR 51370437592 / job 158713590014; cumulative push 51370414589 / job 158713507701; cumulative PR 51370437514 / job 158713590383. Totals: M1–M6 83/83; stack/unwind 6/6; nonvolatile ABI 24/24; typed ABI 61/61; 7A 23/23; 7B 39/39; 7C 70/70; 7D 34/34; encoding 6/6 = **340 functional/regression checks plus six encoding checks**.
- Stage artifact IDs: push 17679585252 (223,563 B; ZIP SHA-256 `6227db5559a91c4c0489df3691d132a7928e685cca0d71faafa2de80f61edcb0`), PR 17677164802 (223,563 B; ZIP SHA-256 `8e201d7501f03f4df44ec218810f997457f0a513f911ba68f5a0628b7a5f5268`). Cumulative push 17679126099 (ZIP SHA-256 `535a5eceafd3925be7681eb8e70c359f3e0cf68c576e63c80ffffe1bf5944340`), PR 17678342307 (ZIP SHA-256 `1be9e0f34faab1ae5337b274d14d8f0aa95501b799e689470e26bd8ea15b74db`). All four are 223,563 B with 37 member files; corresponding push/PR pairs have byte-identical members.
- Independently rehashed the five source PEs, five IR-only PEs and five IR JSON files against manifest; all 15 bindings match. Independently parsed all five raw IR PEs: AMD64 PE32+, exactly six sections `.text/.rdata/.idata/.reloc/.pdata/.xdata`, 9 import descriptors / 31 named imports, DIR64 relocation and valid `.pdata` / Version 1 `.xdata` unwind references. Each IR PE passed PE verification in the Windows test run.
- **Boundary:** the AST-free guarantee is for the dedicated serialized-IR selector. The existing source-mode AST emitter remains the compatibility path. The transient builder may retain source AST/action objects for that path, but they are absent from the JSON dump and are not consumed by JSON-native codegen. General builtin/intrinsic, arbitrary Win64 API-call and string-concatenation/substring opcode support is not claimed outside the five fixture set.
- No default-branch files or PRs #270–#277 were modified. No successor issue/branch was generated; owner review is required before a follow-on 7D-2B scope.


## Increment 7D-2A — extended IR CFG value and pointer-to-struct fixtures (2026-12-23)

- Implementation/test commit: `31ac1de1711cbf8ac603d84c92a54805f551aff5`, directly on the existing 7D-2A branch.
- The nested-control fixture now tests logical values through two Boolean Phi joins and proves the side-effecting right-hand calls are skipped for `false && mark(...)` and `true || mark(...)`; expected first output is sentinel `0`, followed by nested-loop result `33`.
- The struct/pointer fixture now tests direct `pair.y` mutation plus `Ptr<Pair>` `pairPointer->y` read/write. Exact source and IR output is `13\n22\n35\n13`. New shape assertions require Pair.y FieldAddr, pointer/field PointeeStore, and NullCheck instructions.
- Existing five-fixture JSON-only compile tests and all 20 malformed compile-path mutations remain in place; only the two fixtures, their expected outputs and targeted IR-shape assertions were expanded. The source compiler remains the reference path.
- **Technical status for this extension: CI / runtime / artifact requalification PENDING** at this entry. Do not promote this test extension until the four required Windows Server 2022 workflows have completed SUCCESS on the exact final documentation head and the expanded IR-produced PEs are raw-inspected.
- The previous 7D-2A qualification remains limited to the original fixture contents at `3e9038181b05ef0e0ff595d5513f4c0ff26c81f3` and docs-only revalidation at `c9c52b9...`; it does not qualify these new fixture cases.
- PR #278 stays OPEN / DRAFT / UNMERGED. Default branch and PRs #270–#277 remain untouched. No successor milestone is generated.


## Increment 7D-2A — Alloca pointer selector correction / expanded regression (2026-12-23)

- Fix commit: `6b76bd87f1877349c71800b53a989e78a34ec543` (parent `5224db198223abfae37e118198851599516ee762`).
- The extended nested/struct tests found a true JSON-backend fault: an `Alloca` result represents the address of local storage, but `Emit-IRLoadValueRax` loaded the slot contents. The invalid result caused a Windows access violation when the IR executable attempted to use `&local` as an internal-call pointer or a `Ptr<Struct>` base.
- The selector now detects an `Alloca` definition and delegates to `Emit-IRAddressRax`, preserving inline-local LEA versus indirect-parameter pointer load semantics. Regular pointer `Load` results remain loaded from their value spill.
- Expanded logical-value regression now calls `mark(&sentinel)` on a true path after verifying `false && mark(...)` and `true || mark(...)` skip their RHS calls. Expected exact output: `1\n33`. This tests typed local-address argument marshalling as well as the Phi short-circuit joins.
- The pointer fixture validates direct struct field write and `Ptr<Pair>` arrow field read/write; expected exact output: `13\n22\n35\n13`.
- The test harness safely probes optional `PointeeStore` metadata under strict mode. The prior missing `if.else` assertion was a follow-on artifact of the earlier shape-check failure preventing the struct module from joining the positive module list.
- **Failed-run record:** Stage push/PR at `d7250fa...` failed because the optional `PointeeStore` property was accessed without checking property presence. After that harness fix, Stage PR at `5224db...` passed source-mode reference output for the new fixtures but failed JSON-only struct execution with exit `-1073741819` after output `13`; this isolated the Alloca-pointer issue. Neither failed head is acceptance evidence.
- **Current disposition for the expanded scope: DEFER pending exact-head requalification.** The four Windows Server 2022 workflows and raw artifact audit must run on the final documentation-bearing head after this fix. PR #278 remains OPEN / DRAFT / UNMERGED; no changes to default branch or PRs #270–#277. No successor milestone is generated.


## Increment 7D-2A — Alloca pointer loads and pointer-local stores corrected (2026-12-23)

- Current implementation/test head before final documentation updates: `226c32aa59d3f3fdfb37212ae79966f397346021`.
- Expanded Stage 7D examples test two short-circuit Boolean value expressions with side effects (`false && mark(&sentinel)`, `true || mark(&sentinel)`) and one direct true-path pointer call. Exact output is `1\n33`.
- The pointer/struct example tests direct `Pair.y` mutation and `Ptr<Pair>` arrow field read/write. Exact output is `13\n22\n35\n13`.
- A failed JSON-only runtime revealed the Alloca pointer semantic was not preserved on all paths. The first fix routed Alloca-backed pointer expression reads through `Emit-IRAddressRax`; the follow-up at `226c32a...` corrects pointer assignment/copy so an Alloca value copies its local/indirect-parameter address, rather than loading the first bytes at that address. Non-Alloca pointer values still copy from their defined register spill slot.
- Test strict-mode optional metadata handling was hardened so absent `PointeeStore` does not throw while checking unrelated stores.
- Heads `d7250fa...` and `5224db...` have recorded Stage push/PR failures. The first was test predicate strict-mode handling; the second exposed the IR-only Pair pointer access violation. These are not qualification evidence.
- **Disposition for expanded test scope: DEFER pending exact-head requalification.** Four Windows Server 2022 workflows and raw IR-PE inspection must pass after this final pointer-store fix. No technical acceptance is inferred from the prior original-fixture 34/34 run.
- PR #278 stays OPEN / DRAFT / UNMERGED; default branch and PRs #270–#277 untouched; no successor milestone.


## Increment 7D-2A — final expanded fixture, source-free PE and exact-head CI evidence (2026-12-23)

**Code/test head:** `27c32768055daa383b9a023b44753d2fb91c97e9`. PR #278 remains OPEN / DRAFT / UNMERGED.

- Implemented/verified the lossless SharnouIR.v2 JSON path through `-CompileIRJsonPath`, mandatory `Verify-SharnouIR`, dedicated `Emit-IRModuleFromInstructions` / `Emit-IRFunctionFromInstructions`, and the six-section PE32+ linker. Source-mode remains the compatibility/reference path.
- Expanded tests now cover short-circuit side effects, direct scalar-pointer calls, struct field assignment, `Ptr<Pair>` arrow field read/write, slice bounds and typed calls, string literals, and sret struct returns. Exact outputs: fixture 01 `1\n33`; fixture 02 `13\n22\n35\n13`; fixture 03 `30\n2\n20`; fixture 04 `IR-native`; fixture 05 `17\n29`.
- Corrected the Alloca address-value handling in both value-load and pointer-local store paths. Alloca carries an address; it must not be interpreted as the first bytes stored in that local. The former JSON-only access violation in the Pair pointer fixture is resolved on this head.
- The test suite invokes each JSON-only compile in a separate PowerShell child process without a source path, executes the result and compares exact stdout / exit status to source-mode reference output. All five IR executables also pass the repository's PE verifier. Twenty malformed compile-path mutations reject with nonzero status and leave no EXE.
- Stage 7D: **34/34**. Four Windows Server 2022 workflows explicitly checked out and verified exact code/test SHA `27c32768055daa383b9a023b44753d2fb91c97e9` and completed SUCCESS:
  - Stage push 51384000019 / job 158760876786.
  - Stage pull_request 51384029267 / job 158760974755.
  - Cumulative push 51383999952 / job 158760878166.
  - Cumulative pull_request 51384029084 / job 158760975283.
- Full totals: M1–M6 83/83; stack/unwind 6/6; RBX runtime ABI 24/24; typed ABI planner 61/61; Stage 7A 23/23; Stage 7B 39/39; Stage 7C 70/70; Stage 7D 34/34; encoding 6/6 = **340 functional assertions + 6 encoding checks**.
- Direct and cumulative Stage 7D push/PR artifacts each contain 37 entries and are byte-identical in payload (37/37); manifest 34/34; all 15 source-PE / IR-PE / JSON hashes match their manifest bindings. ZIP SHA-256: direct push 17683589901 `c667c6cd3fc4f822539b78dbd5c01dc02b1f17964b678c136d371a06d34f9257`; direct PR 17684243505 `eab9e4b02a9825290a593a6fe99037e2c6307ec0516a52044e5a6748c8ce3633`; cumulative push 17684398566 `4e13a1af316a3ebd04a5a42a76c1660fb5432c23beb9ae725029f22a3e263ee2`; cumulative PR 17684112070 `e68deed42e8c4ddd6b0a997aa979e2a608e786abae9acd2e2096941ef19a37dd`.
- Raw PE audit: all five IR-only PEs parse as AMD64 PE32+, the expected six sections, 9 import descriptors / 31 names, DIR64 relocation and mapped .pdata/.xdata Version 1 unwind structures. All five pass strict PE verification on Windows. Raw semantic audit: serialized JSON has no `Actions` / `AstCondition`; CondBr conditions are typed Boolean registers; logical control uses Boolean Phi CFG joins.
- **Disposition: technical qualification PASS for five-fixture 7D-2A scope; owner acceptance PENDING.** No universal selector coverage beyond tested opcodes/builtins is claimed. No successor milestone until owner review. Default branch and PRs #270–#277 untouched.
- This entry is part of the documentation-only follow-up after the above code/test-head runs. The final documentation-bearing branch head created by this register update requires its own four exact-head workflow rerun; do not claim that rerun in this entry until the runs complete.


## Documentation-head qualification correction — 2026-12-23

The preceding documentation-bearing HEAD `86e95223331fb56f6b60be4017017ba5081af25d` did complete all four exact-head Windows Server 2022 workflows with SUCCESS. The exact runs and jobs are Stage push 51385247446 / 158765225239; Stage PR 51385265513 / 158765288200; cumulative push 51385247558 / 158765224475; and cumulative PR 51385265673 / 158765288799. Every job verified its checkout SHA. Stage 7D 34/34; M1–M6 83/83; stack/unwind 6/6; RBX runtime ABI 24/24; typed ABI planner 61/61; Stage 7A 23/23; 7B 39/39; 7C 70/70; encoding 6/6.

The 86e final-head Stage 7D artifacts were downloaded from all four workflow lanes. Each contains 37 entries; corresponding payloads are byte-identical across all four archives. Manifest 34/34; file bindings 15/15. All five IR-only PEs were independently raw-parsed as AMD64 PE32+ with the six expected sections, imports/relocations, .pdata/.xdata unwind metadata, and DIR64 relocations. Their serialized IR inputs contain no AST/action properties and use typed Boolean CondBr registers.

**Correction to the immediately preceding pending note:** the requalification described above is complete for `86e95223331fb56f6b60be4017017ba5081af25d`. This register update itself creates a new documentation-only branch head, which must receive the same four exact-head workflow rerun before that newer head can be called qualified. No compiler or test code is changed by this documentation update.


## Increment 7D-2A — canonical BasicBlocks selector-input verifier hardening and final code/test-head qualification (2026-12-23)

- Branch: milestone-7d-ir-native-codegen-20261223; code/test head b601c40af0a9d0b3c9a83fd71ad914621ecf03bf. PR #278 remains OPEN / DRAFT / UNMERGED.
- Blocker found and fixed: the verifier had consumed the compatibility FunctionIR.Blocks view while Emit-IRFunctionFromInstructions consumes FunctionIR.BasicBlocks. This allowed a JSON mutation to change the actual selector input without changing the table the verifier checked. New-IRFunction now emits both views; Verify-SharnouIR requires both, checks count and exact serialized projection equality, then validates canonical BasicBlocks. Source mode remains on its existing codegen path.
- Tests/Test-Stage7D.ps1 now traverses canonical BasicBlocks, asserts both views agree, and adds a 21st malformed compile-path mutation that changes only BasicBlocks. CompileIRJsonPath rejects it before EXE emission. Stage 7D is 35/35.
- Four exact-head Windows Server 2022 lanes all SUCCESS; each verifies checkout SHA b601c40af0a9d0b3c9a83fd71ad914621ecf03bf: Stage push 51391140298 / job 158785785297; Stage PR 51391156991 / job 158785842471; cumulative push 51391140229 / job 158785785120; cumulative PR 51391156583 / job 158785842142.
- Cumulative counts: M1–M6 83/83; stack/unwind 6/6; RBX runtime ABI 24/24; Win64 typed ABI planner 61/61; Stage 7A 23/23; 7B 39/39; 7C 70/70; 7D 35/35; encoding 6/6 — 341 functional/regression assertions plus 6 encoding checks.
- Four Stage 7D artifacts (IDs 17687581233, 17687307120, 17687412348, 17688386637) are 308,528 bytes each, contain the same 38 member names and 38/38 byte-identical payloads. All manifests report 35/35; five source PE, five IR-only PE and five IR JSON bindings recompute. Raw audit parsed ten PE files as AMD64 PE32+ with the exact six sections, nine import DLL descriptors / 31 names, a DIR64 relocation to .rdata, and valid .pdata/.xdata Version 1 unwind mappings.
- Five serialized IR dumps contain no Actions or AstCondition properties, use typed Boolean %vN CondBr conditions and contain no eager LogicalAnd/LogicalOr opcodes. Five separate-process source-free JSON builds execute and match source-mode output: 1\n33, 13\n22\n35\n13, 30\n2\n20, IR-native, 17\n29. All five IR-only PE payloads are byte-identical across all four direct/cumulative push/PR archives.
- Disposition: technical qualification PASS for the defined five-fixture 7D-2A scope; owner acceptance PENDING. The verifier-selector view mismatch is addressed. No general support is claimed for untested builtins/intrinsics or arbitrary runtime API calls. Keep PR #278 open/draft. No successor milestone until owner review; default branch and PRs #270–#277 remain untouched.
- This is a documentation-only descendant and requires the four exact-head workflows on that descendant before the descendant itself may be called the final qualified branch head.


## Issue #279 — Increment 7D-2B full AST-free IR backend (2026-12-23)

- Owner authorization received; execution branch `milestone-7d-ir-complete-backend-20261223`, directly based on verified Increment 7D-2A HEAD `42f2ab788ef3e1cefeac71223a7636caccf68bd1`. Current implementation/test/workflow HEAD: `e9a901662a0a57686741373f50ff59276c42d501`.
- Scope under implementation: typed RuntimeBuiltin IR and canonical Win64 import descriptors; source/JSON compilation convergence through the verifier and AST-free backend; string concatenation/substrings/char indexing; heap Byte[]/Int64[] arrays; slice/index checking; scalar-width normalization; expanded source/IR differential tests and verifier mutations.
- Initial source and workflow changes are present. Exact-head Windows Server 2022 push/PR runs and raw PE artifact inspection remain outstanding. No qualification PASS is asserted.
- Disposition: **IN PROGRESS / NOT ACCEPTED**. Retain Draft PR status and prohibit promotion/merge until all four exact-head lanes and PE evidence are independently reviewed and the owner supplies final disposition.


## Increment 7D-2B — exact-head qualification record (2026-12-23)

Code/test HEAD `ab113d01cbb9ea8ed01e000eda4aadc4eddbb7dd` (parent `42f2ab788ef3e1cefeac71223a7636caccf68bd1`) passed all four Windows Server 2022 lanes: push Stage 7A–7D run 51439714674/job 158953591004; push cumulative run 51439714650/job 158953590752; pull_request Stage run 51439724171/job 158953622443; pull_request cumulative run 51439724210/job 158953623120. All checked out the exact SHA and completed SUCCESS with no failed steps.

Cumulative exact logged counts: M1–M6 83/83; stack/unwind 6/6; RBX ABI 24/24; typed ABI planner 61/61; Stage 7A 23/23; 7B 39/39; 7C 70/70; 7D 57/57; source encoding 6/6 = 363 functional/regression assertions + 6 encoding checks. Final-head push/PR artifacts were downloaded and locally hash-verified: Stage 7D direct IDs 17708935800/17708001525 and cumulative IDs 17708520849/17708102632 (445,455 bytes each); Stage 7B 17707991510/17708762633 (7,704 bytes each); Stage 7C 17707157939/17708218891 (71,716 bytes each); Win64 ABI 17705989784/17709165510 (136,199 bytes each). Their ZIP SHA-256s and exact member-payload equality are recorded in `Docs/AI-SESSION-STATE.md`.

Pairwise push/PR payloads matched for Stage 7D 66/66, Stage 7B 6/6, Stage 7C 70/70 and Win64 ABI 2/2; standalone and cumulative Stage 7D payloads also matched 66/66 per event. Independent raw PE inspection passed 142 unique push/PR executable entries plus 44 direct Stage 7D duplicate entries (186 parse operations): AMD64 PE32+, six exact sections, bounded import/IAT/relocation/exception directories, 9 import descriptors / 4 DLLs / 31 names / 40 IAT slots, DIR64 relocation to `.rdata`, valid sorted `.pdata` ranges and Version 1 `.xdata` unwind records. Stage 7D manifest 57/57; all 11 source and IR-only pairs are hash-identical.

Disposition: technical qualification PASS on code/test HEAD `ab113d01cbb9ea8ed01e000eda4aadc4eddbb7dd`; **owner acceptance pending**. PR #280 remains OPEN / DRAFT / UNMERGED. No promotion or merge. This documentation update creates a new HEAD and therefore requires its own four exact-head Windows Server 2022 workflow runs and artifact inspection before the new documentation-bearing HEAD is qualified. Default branch and PRs #270–#278 remain untouched.


---

## Milestone 7E — Win64 ABI and PE32+ hardening (2026-12-24)

- Branch `milestone-7e-abi-pe-hardening-20261223`; exact 7D-2B base `3048071eb61636656ffd90848f8b2890431ba193`; code/test HEAD `bfd803b87e9e6dee9d35af59c27f041a15bba0bc`. The branch and Draft PR #281 were already present; branch ancestry is 4 commits ahead / 0 behind the requested base. PR #281 remains OPEN / DRAFT / UNMERGED and targets that exact base.
- All four exact-code/test-head Windows Server 2022 push/pull_request lanes succeeded: runs 51450247543, 51450247641, 51450257759, 51450257703. Each verified the exact HEAD. Cumulative totals: M1–M6 83; stack/unwind 6; runtime nonvolatile ABI 24; typed ABI planner 61; 7A 23; 7B 39; 7C 70; 7D 57; 7E 16 = **379/379 functional checks**, plus encoding 6/6.
- Four Stage 7E artifact ZIPs (IDs 17710729022, 17712524595, 17712401621, 17711543035) are each 150,749 bytes; their 25/25 member payloads match across all lanes. Independently parsed all eight positive PE entries (source and source-free IR pairs): exact six-section AMD64 PE32+ layout, 0x1000/0x200 alignments, 0x8140 DLL characteristics, valid SizeOfHeaders/SizeOfImage, 9 import descriptors / 31 names, bounded non-overlapping IAT/ILT/Hint-Name data, DIR64 relocation, sorted .pdata, and Version 1 .xdata unwind codes. All four positive fixture pairs are byte-identical.
- Stage 7E negative evidence deterministically rejects four tampered PEs (header flags, unsorted .pdata, out-of-range .xdata RVA, broken relocation block) and four malformed IR ABI/frame descriptors before output, plus aggregate/array-by-value external import source. Manifest: 16/16.
- Implemented examples exercise 7-argument CreateFileA, 5-argument ReadFile/WriteFile, nested external/nonvolatile register stress, four-function unwind ranges, and a 511-local deep stack frame with `__sharnou_chkstk`.
- **Known boundary:** this is the tested fixed/canonical runtime import and compiler-owned builtin path, not evidence of arbitrary user-declared external FFI or OS-level `RtlLookupFunctionEntry`/`RtlVirtualUnwind` execution. The generated positive frames exercise UWOP_ALLOC_LARGE; verifier support for UWOP_ALLOC_SMALL is present but not generated under the current >=4 KiB frame policy.
- **Disposition: DEFER / NOT ACCEPTED** pending owner review. CI/PE evidence is not owner acceptance. Keep #281 open/draft/unmerged; no promotion, default integration, or next milestone. Default branch and PRs #270–#280 remain untouched.
- See the exact run/artifact table and ZIP SHA-256 values in the Milestone 7E section of `Docs/AI-SESSION-STATE.md`. This register commit is documentation-only and requires its own exact-head workflow rerun before the documentation-bearing head is called qualified.


---

## Stage 8A — exact-head qualification record (2026-12-24)

- Branch `stage8a-selfhost-frontend-20261224`; PR #283; code/test HEAD `398f8d5698c5d04b98b1b26c17f1e0bc2f5fdd8a`. Four exact-head Windows Server 2022 lanes completed SUCCESS with no failed steps: Stage 7A–8A push run 51482875875/job 159099535616; cumulative M1–M6 + Win64 ABI + Stage 7A–8A push run 51482875873/job 159099535930; Stage 7A–8A pull_request run 51482882438/job 159099559410; cumulative pull_request run 51482882370/job 159099559527.
- Stage 8A manifest and both direct/cumulative logs: 37/37 passed, 0 failed. Positive Stage0/Stage1 token kind+source-span and AST shape differential, span boundaries and deterministic dumps pass for three frontend fixtures. Six negative lexical/syntax fixtures are rejected by both Stage0 and Stage1 with source-located diagnostics. The manifest is `Sharnou.Stage8A.Evidence.v1`, `Result=PASS`, three positives, six negatives.
- Cumulative totals on the code/test HEAD: M1–M6 83; stack/unwind 6; runtime nonvolatile ABI 24; typed ABI planner 61; Stage 7A 23; 7B 39; 7C 70; 7D 57; 7E 16; Stage 8A 37 = **416/416 functional/regression checks**, plus source encoding 6/6.
- All four Stage 8A ZIPs (IDs 17726445712, 17725223152, 17725872110, 17727275108) are 574,251 bytes. Their ZIP SHA-256 values are recorded in the Stage 8A section of `Docs/AI-SESSION-STATE.md`; their archive hashes vary due to timestamps, but an independent extracted-payload audit confirmed 19/19 member files byte-identical across all four archives.
- Independent PE audit of the 216,064-byte `Stage1Frontend.exe`: SHA-256 `EE02240C146BE137EFD6D080CC5399494A14ECDCD9981F6B7A82096590C95862`; AMD64 PE32+, `DllCharacteristics=0x8140`, exact ordered six-section layout, 9 import descriptors / 31 named imports / 4 DLLs, aligned IAT, expected DIR64 relocation, 36 sorted/non-overlapping `.pdata` records and 36 valid Version 1 RBP `.xdata` unwind records. Full raw PE/manifest evidence is recorded in `Docs/AI-SESSION-STATE.md`.
- Defects corrected during qualification: surplus source closing brace; additive IR spill + AST temp frame sizing (the old max calculation caused scratch-buffer/argument overlap); invalid `UTF8Encoding.WriteAllText` test call; synthetic trailing newline that changed the negative EOF source location. Temporary diagnostics were removed before the qualified code/test HEAD.
- **Disposition: technical qualification PASS; owner acceptance PENDING — DEFER / NOT ACCEPTED.** PR #283 remains OPEN / DRAFT / UNMERGED. Do not promote, merge, or integrate to default. This append is documentation-only and its new exact HEAD must pass all four Windows Server 2022 workflows before the documentation-bearing HEAD itself is called qualified. Default branch and PRs #270–#281 remain untouched.


---

## Stage 8B — semantic checker / typed CFG IR progress (2026-12-24)

- Branch `stage8b-selfhost-ir-verifier-20261224`; PR #284; code/test HEAD `f83d01ecd6d4f5ec805de96cbdf0a933d4bd3ddc`, based on Stage 8A `d01df0d462b67da05fb61e63f966b6b3a89d3c1f`.
- Four exact-code/test-head Windows Server 2022 workflows all completed SUCCESS: Stage push run 51582126098/job 159426519956; cumulative push 51582126149/job 159426520425; Stage pull_request 51582133675/job 159426546912; cumulative pull_request 51582133702/job 159426547429.
- Cumulative checks: M1–M6 83; stack/unwind 6; runtime nonvolatile ABI 24; typed ABI planner 61; Stage 7A 23; 7B 39; 7C 70; 7D 57; 7E 16; 8A 37; Stage 8B 25 = **441/441 functional checks**, plus source encoding 6/6.
- Stage 8B manifest: 25/25, three positive literal-print fixtures, 14 source-located negative semantic fixtures. Four Stage 8B artifacts (IDs 17767271883, 17766937325, 17767411588, 17767802873; each 132,674 bytes) contain 19/19 byte-identical payload files across lanes. All three emitted IR JSON files pass strict JSON parsing. The 533,504-byte Stage1MiddleEnd.exe SHA-256 is `0643e6e03f2d5e09094aebb0247515d9c96938a944715609f9f48f440c2a2167`; independent PE audit found AMD64 PE32+, exact six-section layout, 31 imports / 4 DLLs, DIR64 relocation, 71 sorted .pdata entries and 71 valid Version 1 .xdata unwind records. All three Stage0 references and three IR-compiled executables also independently parse as AMD64 PE32+.
- The source-span identifier equality bug was fixed: the old helper compared token offsets, not identifier bytes, which caused equal names at different locations to be treated as distinct. The helper now compares the original source-buffer byte spans; duplicate struct fields, unknown struct types, duplicate function names, function calls and variable references are exercised by the negative suite.
- **Scope remains materially incomplete:** current IR lowering only accepts top-level integer-literal print statements into a single entry function with two blocks. It does not lower functions, arithmetic, comparisons, if/else, loops, short-circuit logic, structs, pointers, slices, null/bounds checks or direct calls. The verifier routines are exercised by a synthetic contract self-test and synthetic two-block/register-flow data, not a complete walk over actual emitted module IR. `Compiler/IrBuilder.sharnou` is still a minimal AST dependency module; most logic remains in the middle-end driver.
- Disposition: **narrow tested-slice technical PASS; Stage 8B overall DEFER / NOT ACCEPTED**. PR #284 remains OPEN / DRAFT / UNMERGED. Do not promote, merge or integrate to default until the requested full lowering and actual-module verifier are implemented, tested on positive CFG/struct/pointer/slice/call fixtures, and independently reviewed. This documentation update is documentation-only; the new documentation-bearing HEAD must receive its own four exact-head Windows Server 2022 workflow runs before it is called qualified.


### Documentation-head workflow correction — 2026-12-24

The documentation-bearing HEAD `595fa852a67dee1022a0b0fcb19a2c711a90fefa` passed all four exact-head Windows Server 2022 workflows: Stage push 51585470097/job 159437651147; cumulative push 51585470139/job 159437651890; Stage pull_request 51585480027/job 159437682861; cumulative pull_request 51585480077/job 159437683988. All four checked out the exact SHA and completed SUCCESS.

The four documentation-head Stage 8B artifacts (IDs 17766829880, 17768697910, 17768492274, 17767897785) were downloaded and audited. Each ZIP is 132,674 bytes; 19/19 payload files match across all four lanes and against the code/test-head payloads. Strict JSON parsing passes for all three IR outputs and the manifest. All seven executable payloads independently parse as AMD64 PE32+; Stage1MiddleEnd.exe remains 533,504 bytes with SHA-256 `0643e6e03f2d5e09094aebb0247515d9c96938a944715609f9f48f440c2a2167`, 31 imports / 4 DLLs, DIR64 relocation and 71 valid .pdata/.xdata unwind records.

This closes the exact-head CI gate for `595fa852a67dee1022a0b0fcb19a2c711a90fefa`. The current scope limitation remains: only literal-print entry programs are lowered, and the verifier contract is not yet applied to a complete actual module. Overall Stage 8B remains **DEFER / NOT ACCEPTED**. This register correction is documentation-only; its new HEAD must receive its own four exact-head workflow runs.


---

## Stage 8B semantic-flow / IR-boundary continuation — 2026-12-24

- Branch `stage8b-selfhost-ir-verifier-20261224`; PR #284; code/test HEAD `0db1c2e36e85fe5ce4697a7164d3b2b044e11a95`, base Stage 8A `d01df0d462b67da05fb61e63f966b6b3a89d3c1f`.
- The existing source-text ABI fix uses `Slice<Byte>` with source-span offsets, not a `String` parameter. A new test probes a `String` function signature and requires it to pass Sema before the intentionally incomplete builder rejects the function declaration.
- Sema now snapshots move/borrow-owner state at `if` joins and loop boundaries; divergent branch moves and loop-dependent outer-owner moves are rejected. Two negative fixtures exercise those cases.
- IR builder helpers now live in `Compiler/IrBuilder.sharnou`; the driver imports the separate builder/verifier modules. The only implemented source lowering remains top-level integer-literal `print`. A new pre-serialization verifier checks the actual supported literal-print CFG and virtual-register def/use sequence; other verifier contracts remain helper-level or synthetic and are not a complete walk of arbitrary emitted modules.
- Stage8B tests are expanded to three literal-print positive cases, 16 semantic negative cases, and a String-parameter Sema boundary check (28 expected assertions, pending execution). The four exact-code/test-head Windows runs 51591933753 / 51591933748 / 51591945873 / 51591945915 were IN_PROGRESS when this entry was written. No results are asserted until raw exact-head status/log/artifact inspection.
- **Disposition: DEFER / NOT ACCEPTED.** Full function/CFG/struct/pointer/slice/call lowering and complete actual-module verifier coverage remain unimplemented. PR #284 stays OPEN / DRAFT / UNMERGED; default branch and PRs #270–#283 remain untouched.


### Exact-head Windows qualification and artifact audit — 2026-12-24

The documentation-bearing code/test snapshot `538d9a4257298b62ac207fc36d140606a2f9d772` passed all four exact-head Windows Server 2022 workflows. Each run checked out that exact SHA; every job completed SUCCESS with zero failed steps:

| Workflow / event | Run | Job | Conclusion |
|---|---:|---:|---|
| Stage 7A–8B / push | [51592396431](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51592396431) | 159460713424 | SUCCESS |
| Cumulative M1–M6 + Win64 ABI + Stage 7A–8B / push | [51592396388](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51592396388) | 159460714125 | SUCCESS |
| Stage 7A–8B / pull_request | [51592403732](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51592403732) | 159460737533 | SUCCESS |
| Cumulative M1–M6 + Win64 ABI + Stage 7A–8B / pull_request | [51592403666](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51592403666) | 159460737664 | SUCCESS |

Both cumulative logs show source-encoding self-tests 6/6, M1–M6 baseline 83/83, stack/unwind 6/6, nonvolatile Win64 runtime ABI 24/24, typed ABI planner 61/61, Stage 7A 23/23, 7B 39/39, 7C 70/70, 7D 57/57, 7E 16/16, Stage 8A 37/37, and Stage 8B 28/28: **444/444 functional/regression checks**, plus encoding meta-tests 6/6. Both Stage 7A–8B workflow logs independently show 28/28 Stage 8B and combined PASS. No job failure was recorded.

The Stage 8B artifact was downloaded from all four runs (IDs 17771621232, 17771512988, 17770897207, 17771845234). Each archive is 135,922 bytes with 20 files. ZIP SHA-256 values: push Stage `81694550fe393f01a5507342048475fbae8574df8217a89890938fe0ec48484e`; push cumulative `52bba5bbdd975d5322cb254da8ef9667b627a9fd60d60044164190e71f9f4330`; pull_request Stage `982a4ebb626d0a4054c3b22fa437c3aa6ace420d9031573f70f3521ddcb24f75`; pull_request cumulative `bb7203645dce84f5ba2dfbc2902d14ec13a01ed698c610451ea5b24d535ae2d6`. Independent per-member SHA-256 comparison confirms **20/20 files byte-identical across all four archives**. Each manifest strictly parses and reports `Result=PASS`, 28 passed, 0 failed, 28 total. All three emitted `SharnouIR.v2` positive JSON files strictly parse.

Independent raw PE parsing of the final-head `Stage1MiddleEnd.exe` confirms 547,328 bytes; SHA-256 `2fd5850c26ee20ed652239c711fc62c3469fbcffd6b842260e41589a06c303db`; AMD64 machine `0x8664`; PE32+ magic `0x020b`; six sections `.text/.rdata/.idata/.reloc/.pdata/.xdata`; section/file alignment `0x1000/0x200`; and `DllCharacteristics=0x8140`. Its **actual PE import table** has 9 import descriptors, 31 named imports across 4 DLLs (`KERNEL32.dll`, `USER32.dll`, `D3D11.dll`, `DXGI.dll`), and IAT RVA `0x86070` / size `0x140`. Its relocation directory has one DIR64 relocation. The exception directory contains 75 sorted, non-overlapping `.pdata` rows and 75 distinct version-1 `.xdata` unwind records; all 75 contain bounded recognized unwind opcodes. The Stage1 executable hash and size are identical in all four downloaded archives. The three Stage0 reference PEs and three IR-compiled PEs are also AMD64 PE32+ six-section executables; all three IR executables have exact runtime stdout/exit parity with the corresponding Stage0 reference runs.

**Scope qualification boundary:** this evidence proves the current bounded literal-print lowering slice, not the requested complete Stage 8B compiler. The builder still lowers only top-level integer-literal `print` statements into one `__entry` function with `entry -> epilogue`. It does not yet lower multi-function source, typed params/locals, arithmetic/comparisons, if/else/while, short-circuit logic, structs/field access, pointers, slices, arrays, direct calls, or the complete set of corresponding actual-module verifier invariants. The broader verifier contracts remain partially helper-/synthetic-tested. Therefore the four Windows CI lanes are **PASS for the checked snapshot**, but overall Stage 8B remains **DEFER / NOT ACCEPTED** until full requested scope and independent review are complete. PR #284 remains OPEN / DRAFT / UNMERGED; no promotion or default-branch integration.

This evidence append itself changes only documentation and creates a new branch HEAD; that new exact HEAD must receive its own four Windows Server 2022 runs before it is described as fully requalified.


### Stage 8B-2 full AST-to-SharnouIR.v2 candidate — 2026-12-24

- Parent/base: Stage 8B verified commit `2792dffb6d61e3fc992a83405a13bfde83b36ea0` on `stage8b-selfhost-ir-verifier-20261224`.
- Candidate branch: `stage8b2-full-ir-lowering-20261224`; draft PR #285 targets the Stage 8B branch. Default `Sharnou-Compiler` and PRs #270–#284 were not modified.
- Added `Compiler/IrBuilderFull.sharnou` with bounded workspace tables for functions, blocks, instructions, operands, locals, register types, struct layouts/fields, returns, loop stack, Phi incoming edges and string pool. Added source AST lowering paths for user functions, parameters/locals, block statements, assignment, nested conditionals, while/break/continue, arithmetic/comparisons, short-circuit branches/Phi, struct aggregates/field addresses, pointers, arrays/slices, bounds/null checks, calls, print, and string literal pools. Full lowering is connected through `Stage8BLowerProgram` and the middle-end driver. Instructions are repacked by owning basic block before verifier traversal/serialization to preserve each block's contiguous instruction range.
- Added `Compiler/IrVerifierFull.sharnou`, called from the full builder before serialization. It traverses actual workspace function/block/instruction/operand/terminator tables and checks block/terminator structure, CFG reachability/dominators, SSA definitions/uses, op/type relations, calls/returns, and safety-check invariants. Phi operands use predecessor-edge dominance rather than ordinary merge-block dominance.
- Sema/Stage0 gained the `sh_string_from_bytes` and `sh_log` runtime bridge needed for JSON emission and logging. Workflow triggers now include the candidate branch for push and pull_request in both Stage 7A and cumulative M1–M6 workflow files.
- `Tests/Test-Stage8B.ps1` now contains three end-to-end full-language fixtures covering nested loops/branches/arithmetic/short-circuit/direct calls, struct/field/pointer access, and arrays/slices/bounds/string literals. For each it invokes Stage1, checks the emitted ModuleIR schema/functions/ops/terminators, invokes Stage0 verification and IR-only compilation, PE-verifies reference and IR executables, and compares stdout/exit code. It also mutates actual emitted modules to test duplicate SSA and missing NullCheck/BoundsCheck rejection.
- **Qualification caveat:** this is a complex, newly connected implementation. The four exact-head Windows Server 2022 push/pull_request Stage and cumulative workflows, raw logs, manifests, and PE artifacts remain the authoritative gates. Do not infer PASS from this source change or the workflow declaration. Any compiler, verifier, runtime, fixture, or artifact discrepancy requires REVISE and another exact-head run. No artifact audit or SUCCESS claim is made by this documentation entry.
- Current disposition: **Stage 8B-2 DEFER / NOT ACCEPTED** pending all four exact-head Windows workflows and independent raw PE/import/unwind/artifact audit, plus inspection of the full lowering behavior against each requested language construct. PR #285 remains OPEN / DRAFT / UNMERGED; no promotion or merge.


## Stage 8B-2 result — exact code/test head 0b844197 — 2026-12-25

- Candidate: `stage8b2-full-ir-lowering-20261224`; PR [#285](https://github.com/Sharnou/Sharnou-Compiler/pull/285), based on `stage8b-selfhost-ir-verifier-20261224` @ `2792dffb6d61e3fc992a83405a13bfde83b36ea0`. Code/test HEAD `0b844197103972baced7961c77dca82c5ec33e02`.
- First-head failure (parent `572786797ef9dec5a86c9daa5264e83a9e0c8267)): `full-03-arrays-slices-strings` rejected by the actual module verifier because `SliceMake` had duplicated its three operands instead of sharing the preceding `BoundsCheck` operand span (verifier 352 / outer diagnostic 603). Commit `0b844197` corrects the operand cursor/span in `Compiler/IrBuilderFull.sharnou`; no verifier contract or schema registry was weakened.
- All four exact-head Windows Server 2022 runs on `0b844197103972baced7961c77dca82c5ec33e02` are SUCCESS with zero failed steps: push Stage [51689157877](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51689157877), push cumulative [51689157955](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51689157955), PR Stage [51689164969](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51689164969), PR cumulative [51689164974](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51689164974).
- Cumulative totals from raw PR log: 457/457 functional/regression checks, plus source encoding 6/6. M1–M6 83/83; stack-probe/unwind 6/6; RBX runtime ABI 24/24; typed ABI planner 61/61; Stage 7A 23/23; 7B 39/39; 7C 70/70; 7D 57/57; 7E 16/16; 8A 37/37; Stage 8B 41/41.
- Stage 8B manifest: `Sharnou.Stage8B.MiddleEnd.Evidence.v1`, PASS, 41 passed / 0 failed / 41 total. Three full fixtures lower to `SharnouIR.v2`, pass Stage0 module validation, and their IR-only PE outputs match Stage0 stdout/exit: control-flow/direct calls => `7`; struct/pointer => `4`; arrays/slices/strings => `2|22|slice-ok`; all exit 0. Duplicate-SSA mutations and missing `NullCheck`/`BoundsCheck` mutations are rejected; 16 negative Sema cases fail closed with source locations.
- Four downloaded `stage8b-selfhost-ir-verifier-0b844197...` archives (push Stage artifact 17811010934; push cumulative 17811081635; PR Stage 17811295433; PR cumulative 17810503611) are each 389,227 bytes / 41 members. ZIP SHA-256s, respectively: `1ce33d34628eaf1a8366d7dcf9e67045f46c6b67763cbda41559215d1022ff03`; `c767cb4982a03b62b724890240bec3b963ba65ed0ca4d34e8d4158da9c73b309`; `b43f5989aa3dd3aec3a2a7bad93078c545e793aa6226719c68b83e9106d82a2a`; `6a2e5f41e920c1c801b2f7d1c6b87acf029a79193977bd247e449a94eb7a2dd9`. All 41 uncompressed member payloads match byte-for-byte across all four.
- Independent raw PE parsing: all 13 executables in each of the four archives passed (52 archive/executable inspections; zero errors). All are AMD64 PE32+ with six exact sections `.text/.rdata/.idata/.reloc/.pdata/.xdata`, `DllCharacteristics=0x8140`, aligned import descriptors/ILT/IAT, 9 import descriptors / 31 named imports / 4 DLLs, DIR64 relocations, sorted non-overlapping `.pdata`, and Version 1 `.xdata`. `Stage1MiddleEnd.exe` is 1,477,120 bytes, SHA-256 `c216574bb3211f8e10ca464caaa5a3ab1295ca00aa513ca140dc757c8acd25e5`; it has 177 sorted `.pdata` rows and 177 distinct Version 1 unwind records. Full 13-file SHA-256 inventory is in the Stage 8B-2 entry in `AI-SESSION-STATE.md`.
- Disposition: **DEFER / NOT ACCEPTED** pending owner review. PR #285 remains OPEN / DRAFT / UNMERGED; do not promote or merge. The evidence append creates a new documentation-bearing HEAD, which must separately pass all four exact-head workflows before the branch tip is called fully requalified. Default branch and PRs #270–#284 remain out of scope.


## Final Stage 8B-2 evidence review — 2026-12-25 — parent documentation HEAD b590ef87

- Rechecked PR #285 and candidate branch `stage8b2-full-ir-lowering-20261224`: exact HEAD `b590ef87df11cc6f1e8ea69758af1a54851adb01`, base Stage 8B branch @ `2792dffb6d61e3fc992a83405a13bfde83b36ea0`; PR OPEN / DRAFT / UNMERGED.
- Exact-head Windows Server 2022 run results on b590ef87: push Stage [51690955253](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51690955253), push cumulative [51690955234](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51690955234), PR cumulative [51690962235](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51690962235), PR Stage [51690962248](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51690962248) — all SUCCESS; zero failed steps.
- Cumulative logs: 457/457 functional/regression; encoding 6/6. M1–M6 83/83, stack/unwind 6/6, runtime ABI 24/24, typed ABI planner 61/61, Stage 7A 23/23, 7B 39/39, 7C 70/70, 7D 57/57, 7E 16/16, 8A 37/37, Stage 8B 41/41. All four Stage 8B raw logs say 41/41 PASS.
- Redownloaded final-head Stage8B artifacts: 17811746347, 17811745964, 17811664009, 17811357655; each 389,227 bytes / 41 members. ZIP SHA-256 values: `dda2e04ffc6ab1dfef956ddf732439ecd6c86bcac49fbb6ce54ef9961d2db7b8`; `eac74eb1f383c93e364c95b879b50f13d5e19cd200e3d73ce0a369d05d0632c8`; `babac4f184b42060d09c9be85d7bde38887c21c5523becf1eda8bc85236d6b89`; `ac08b455026558d91f7ae35318702bc81e4180b15c43651905cb614a1710fa2d`.
- Four-way payload check: 41/41 member names and all uncompressed bytes identical across push Stage, push cumulative, PR Stage and PR cumulative.
- Stage8B manifests on all four archives: `PASS`, 41 passed / 0 failed / 41 total. Each archive's 13 executables passed the independent AMD64 PE32+ audit (52/52 total); six sections, `DllCharacteristics=0x8140`, aligned imports/ILT/IAT, 9 descriptors / 31 named symbols, DIR64 relocation, sorted non-overlapping `.pdata`, Version 1 `.xdata`. Stage1MiddleEnd.exe: 1,477,120 bytes; SHA-256 `c216574bb3211f8e10ca464caaa5a3ab1295ca00aa513ca140dc757c8acd25e5`; 177 `.pdata` rows and 177 unique Version 1 unwind records.
- This entry's documentation-only commit is itself a new candidate HEAD and will be verified with all four Windows lanes. The final exact SHA/run IDs are recorded in PR #285 and Issue #8 final qualification comments. Overall status remains **DEFER / NOT ACCEPTED** until owner review; no merge or promotion. Default branch and PRs #270–#284 remain untouched.


## Stage 8C-1 candidate technical qualification — PR #286 — 2026-12-29

- Candidate branch: stage8c1-selfhost-codegen-pe-20261225; final pre-documentation code/test HEAD b588331154c48b9f42c445e9954452786e962efa. PR #286 remains OPEN / DRAFT / UNMERGED; base stage8b2-full-ir-lowering-20261224 @ 32de099354cf9211020b342433fd919d2593ec87.
- Initial head 09632326dec487e693e787dde0efd1c2312a85e1 failed all four requested lanes. The original push/PR full-01 compiler stdout logs were identical (5130 bytes, SHA-256 217507d946846091f6000bae5681852afcdecfbca8da609ae8551b1850b38cd5), with 92 pre-instruction markers and 91 post-instruction markers; stderr was empty. The log did not include an instruction index/opcode. Source analysis confirmed the high-arity Win64 forwarding defect: three independent Slice<Int64> register-context parameters were forwarded through Stage8CX64EmitInstruction and nested helpers. The backend now uses one bounded 3072-element registerContext Slice, with separate 1024-element slots/ops/types ranges. Descriptor Param/store handling preserves both qwords; array allocation uses a full-width descriptor length store; SliceMake derives the element width from its result type. Six-argument nested Slice forwarding is now a positive regression fixture.
- All four exact-head Windows Server 2022 workflows at b588331154c48b9f42c445e9954452786e962efa completed SUCCESS, zero failed steps: push Stage run 52366593771/job 161971728287; push cumulative run 52366593784/job 161974745509; PR Stage run 52366597802/job 161974773549; PR cumulative run 52366597795/job 161973066578.
- Cumulative logs agree: M1-M6 83/83; stack/unwind 6/6; runtime Win64 ABI 24/24; typed ABI planner 61/61; 7A 23/23; 7B 39/39; 7C 70/70; 7D 57/57; 7E 16/16; 8A 37/37; 8B 41/41; 8C-1 21/21. Total 478/478 functional checks, plus source-encoding self-tests 6/6. Stage 8C-1 manifest is PASS, 21 passed / 0 failed / 21 total.
- Final-head artifacts: push Stage ID 18082411504, 453958 bytes, SHA-256 d980384a3579be26fb4abfbab697a8ec173e0a1b683fed4d60e7f675ee4ecb44; push cumulative ID 18080584125, 453958 bytes, SHA-256 21e927c4515a593043b02cd30c4039928dada511faddfab6baf77baee13edc94; PR Stage ID 18081466991, 453958 bytes, SHA-256 9ce1cef30ff71217a0f51039f90d7398c656a4cc4dc924c24080a03489abb3b6; PR cumulative ID 18079803632, 453958 bytes, SHA-256 82e061dda669ce263450f2e189353248800004ec29d51d362457c6ae71b07bc0. All four have 35/35 identical member names and byte-identical uncompressed payloads.
- Stage1Compiler.exe is 2016768 bytes, SHA-256 8bdbeccbc9637e9edfac99a041e08609c9cf68afbbe1625df67e9862c521bede; manifest hash matches. Stage1 compile stdout is exactly the 35-byte sole success message with empty stderr for all three positive fixtures. Stage0/Stage1 runtime output and exit code match for control-flow/calls, structs/pointers, and arrays/slices/strings. Four negative compile cases fail closed; seven runtime guard executables exit with classified code 21.
- Independent raw PE audit: 14 executables per archive (Stage1Compiler.exe, three Stage0 references, three Stage1 positive-fixture outputs, seven Stage1 runtime-guard outputs); 56/56 inspections passed with zero errors. Every image is AMD64 0x8664 / PE32+ 0x20B, exact six-section order .text/.rdata/.idata/.reloc/.pdata/.xdata, DllCharacteristics 0x8140, section/file alignment 0x1000/0x200, aligned imports/ILT/IAT, nine import descriptors / 31 named imports across KERNEL32.dll, USER32.dll, D3D11.dll and DXGI.dll, DIR64 relocation, sorted non-overlapping .pdata, and bounded Version 1 .xdata. Stage1Compiler.exe has 230 .pdata and 230 .xdata records. Full executable byte/hash inventory is recorded in Docs/AI-SESSION-STATE.md.
- Disposition: **TECHNICAL QUALIFICATION PASS; DEFER / NOT ACCEPTED pending owner review.** No default-branch promotion, merge, or release. PR #286 remains OPEN / DRAFT / UNMERGED. PRs #270–#285 and default branch were not modified.
- Proposed next candidate after owner review: Stage 8C-2 deterministic self-hosted compiler bootstrap, requiring Stage1 -> Stage2 -> Stage3 rebuild reproducibility, executable hash/behavior equivalence, complete positive/negative/runtime regression reruns, and independent PE audit. Proposal only; no branch or implementation authorized.

### Stage 8C-1 exact-head PE/artifact re-audit — 2026-12-29 — evidence HEAD 54bd6ed2

The exact-head candidate branch/PR was rechecked at `54bd6ed2bb197eee9f48d66dcf092826fbabea1c` (base `stage8b2-full-ir-lowering-20261224` @ `32de099354cf9211020b342433fd919d2593ec87`). PR #286 remains OPEN / DRAFT / UNMERGED. This SHA is a documentation-bearing successor to the qualified Stage 8C-1 code/test HEAD; it corrects the previously transcribed `full-02-struct-pointer.stage1.exe` digest.

- Original failing push/PR stdout files were re-downloaded: identical 5,130-byte payload, SHA-256 `217507d946846091f6000bae5681852afcdecfbca8da609ae8551b1850b38cd5`, 92 BEFORE / 91 AFTER instruction markers, empty stderr. The debug stream proves entry into emitter invocation 92 without matching return but omits instruction index/opcode; it cannot name the exact IR opcode. Source inspection identified the high-arity Win64 context-slice forwarding defect and subsequent fixture runtime exposed a second descriptor-value copy defect. The fixes consolidate the register context into one bounded 3,072-element context and preserve both qwords of String/Slice/Array descriptors on Param and store paths; struct by-reference handling remains distinct. Full-width array length initialization and typed SliceMake width are also corrected.
- Four exact-head Windows Server 2022 runs checked out/verified `54bd6ed2bb197eee9f48d66dcf092826fbabea1c` and concluded SUCCESS / zero failed steps: push Stage [52396688932](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/52396688932), push cumulative [52396688960](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/52396688960), PR Stage [52396695037](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/52396695037), PR cumulative [52396695070](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/52396695070). Jobs: 162076438676, 162076138171, 162076486733, 162075931711 respectively.
- Cumulative counts: M1–M6 83/83; stack/unwind 6/6; Win64 runtime ABI 24/24; typed ABI planner 61/61; 7A 23/23; 7B 39/39; 7C 70/70; 7D 57/57; 7E 16/16; 8A 37/37; 8B 41/41; 8C-1 21/21 = 478/478, plus source encoding 6/6. Stage-only lanes also report combined Stage 7A–8C-1 PASS.
- Four artifact ZIPs (all 453,958 bytes / 35 members): push Stage ID 18093244013, SHA-256 `752b2fefd91db6627df3449a6643188d132755b397d8b73c78737ee6491bb6d5`; push cumulative ID 18090999817, SHA-256 `054300d8a61832423fc6548917cd95f7b505af1040e90c19c43714de553ed883`; PR Stage ID 18094212283, SHA-256 `8333432520feb98a55050fddac7c2cb01210b1dad1d6e992c0c5e0a35e5f821c`; PR cumulative ID 18093838772, SHA-256 `0949d372a2108e2584a759ab13cb5922d19f9f5904254e04107d7861f8a28c43`. Locally recomputed hashes match GitHub artifact digests. All 35 uncompressed member payloads are byte-identical across the four archives.
- All four Stage 8C-1 manifests: PASS, 21 passed / 0 failed / 21 total. Stage1Compiler.exe 2,016,768 bytes, SHA-256 `8bdbeccbc9637e9edfac99a041e08609c9cf68afbbe1625df67e9862c521bede`. Three positive compiler stdout files contain exactly the sole 35-byte success message; all stderr files are zero bytes. Stage0/Stage1 runtime fixtures match; four compiler-negative cases reject fail-closed; seven runtime guards return classified exit 21.
- Independent PE parse: 14 executables/archive × four archives = 56 inspections, zero errors. Every PE is AMD64 0x8664 / PE32+ 0x20B, exact six-section order, DllCharacteristics 0x8140, 0x1000/0x200 alignments, nine import descriptors / 31 named imports / four DLLs, aligned ILT/IAT, DIR64 relocation, sorted non-overlapping .pdata, Version 1 .xdata; manifest hashes match all actual EXEs. Stage1Compiler.exe has 230 .pdata and 230 distinct .xdata records. The corrected `full-02-struct-pointer.stage1.exe` SHA-256 is `a18614c21b48a218023c3b9dedf3ca107aa50fc21dfd0b17acf8bc1ae3919630`.

Disposition: **TECHNICAL QUALIFICATION PASS; DEFER / NOT ACCEPTED pending owner review**. PR #286 stays OPEN / DRAFT / UNMERGED. No default-branch promotion, merge, or release; PRs #270–#285 remain untouched. This documentation update itself creates a successor HEAD and requires its own four exact-head Windows runs and artifact audit. Record the successor SHA/run IDs/final audit in PR #286 and Issue #8 comments. Stage 8C-2 deterministic self-hosted bootstrap is a proposal only after owner review; no successor branch or implementation is authorized.


## Stage 8C-2 — full self-hosting bootstrap fixed-point candidate — 2026-12-29

- **Owner authorization:** granted for Stage0 → Stage1 → Stage2 → Stage3 bootstrap and the fixed-point requirement SHA-256(Stage2Compiler.exe) == SHA-256(Stage3Compiler.exe).
- **Repository/base identity:** `Sharnou/Sharnou-Compiler`; candidate branch `stage8c2-selfhost-bootstrap-20261229`; Draft PR #287; exact base `stage8c1-selfhost-codegen-pe-20261225` @ `b8c6b2a77fc280ea14ba7ccac4e2cb2421022a17`. The branch/PR already existed at session preflight and were continued without force-recreation. PR #287 remains OPEN / DRAFT / UNMERGED.
- **Stage 8C-1 preflight:** all four exact-base Windows Server 2022 runs completed SUCCESS: push Stage 7A 52412984724; push M1–M6 52412984575; PR Stage 7A 52412985456; PR M1–M6 52412985353. Confirmation was posted on PR #286 and Issue #8. No Stage 8C-1 commit was made.
- **Implementation present on candidate branch:** a deterministic, dependency-first import closure from `SharnouStage1.sharnou` covers the ten modules Ast, Token, Lexer, Parser, Sema, IrBuilderFull, IrVerifierFull, CodeGenX64, PeLinker and SharnouStage1. Source-level measurement at the requested base: 402,094 characters across the ten modules and 229 declared `fn` definitions. Static capacity review found a 256-function IR ceiling, 1,087,808-element Int64 IR workspace, 16 MiB code buffer, 4 MiB data buffer, 8,197 labels, 1,024 runtime-function entries, 131,072 fixup entries, and input-derived token/AST allocations. These are source/capacity checks only, not a successful compiler execution.
- **Determinism:** both Stage0 and native PE writers explicitly zero the COFF `TimeDateStamp`. Stage2/Stage3 PE verification requires a zero timestamp. Source logic alone does not establish byte equality.
- **First CI failure and repair:** initial observed candidate HEAD `88cb7210930c2fbc3f5bc4be526c728eb0a664af` hit Windows native stack-overflow exit `0xC00000FD` during Stage1 compilation after parser completion and before semantic-analysis completion. Temporary TRACE instrumentation used for localization breached the Stage 8C-1 source-hygiene guard. Repair at code/test HEAD `01652df04d414197e117526d23408df0f837d0c2`: Stage0 and self-hosted PE outputs now request 64 MiB stack reserve / 64 KiB commit; Stage 8C-2 PE inspection asserts and records those fields; all temporary Stage1 trace-option/TRACE source instrumentation was removed.
- **Code/test exact-head CI state:** for `01652df04d414197e117526d23408df0f837d0c2`, push Stage 7A–8C-1 run 52435753267 was pending; push cumulative run 52435753286 was in progress (job 162206302221, stack-probe/unwind step); PR cumulative run 52435756013 was pending; PR Stage run 52435756014 was in progress (job 162206308016, combined Stage 7A–8C-1 step). No failed step had been reported at last poll, but none of these four runs had concluded. This is PENDING, not SUCCESS.
- `Tests/Test-Stage8C2.ps1` is integrated into `Test.ps1` and both workflow files. Both workflow files include the candidate branch in push/pull_request filters, invoke the Stage 8C-2 test and upload `Build/Stage8C2Evidence/`.
- **Unclosed qualification gates:** all four exact-head CI runs must finish SUCCESS; raw log must show Stage0→Stage1→Stage2→Stage3 completed; Stage2/Stage3 SHA-256 equality must be observed; positive/runtime-negative/invalid-source checks must pass; Stage1Compiler.exe, Stage2Compiler.exe and Stage3Compiler.exe must be downloaded and independently PE-audited; archive/member identity and manifest hashes must be reconciled. No Stage1/Stage2/Stage3 artifact set has yet been audited.
- **Disposition: DEFER / NOT ACCEPTED pending evidence and owner review.** Do not infer acceptance from the branch, workflow wiring, source bundle or test harness. Keep PR #287 OPEN / DRAFT / UNMERGED. The default branch and PRs #270–#286 remain unchanged.
- The accompanying session-state append creates a documentation-bearing successor HEAD; that successor must also receive all four exact-head Windows Server 2022 workflow results before it can be treated as requalified. Record the successor SHA, run IDs, artifacts and actual audits only after those results exist.


### Stage 8C-2 native bootstrap evidence and IR-lowering blocker — 2026-12-29

This follow-up supersedes the earlier Stage8C2 pending-only snapshot. It records a concrete failure on a prior code/test HEAD and the diagnostic repair; it is not qualification.

- **Current code/test head before this documentation commit:** `d57a70cc56355576925804d898c90dbcf3dad36e` on `stage8c2-selfhost-bootstrap-20261229`, PR #287 OPEN / DRAFT / UNMERGED, base `stage8c1-selfhost-codegen-pe-20261225` @ `b8c6b2a77fc280ea14ba7ccac4e2cb2421022a17`.
- Initial Windows Stage1 bootstrap had stack-overflow exit `0xC00000FD`; Stage0 and native PE stack reserve/commit were raised to 64 MiB / 64 KiB. A later attempt successfully emitted Stage1Compiler.exe, then Stage1 rejected the entire 10-module compiler bundle during IR lowering (native exit 18). Stage2 was not produced, so Stage3, hash fixed point and fixture parity were not reached.
- The run `52435756013` / job `162207849303` produced artifact `18109891587` (ZIP 481,900 bytes; SHA-256 `c62e83e5d9655d690cc58be057d7ba8ea702e42adc4fb8789120af6bd1fa5908`). Its deterministic bundle had 403,371 bytes and SHA-256 `2686FFD9BBEBBC68640E08B604D0E06A6C5BEFF3B1E4577E1E5BC3B8D0283EF7`; Stage1Compiler.exe had 2,017,792 bytes and SHA-256 `52fbbac8e00bc3b18d1a9277878f8b9d4e7ea0fd08f5c796b4341358b254cfda`. No Stage2 or Stage3 binary was present.
- Independent PE audit of that Stage1 binary confirmed AMD64 `0x8664` / PE32+ `0x20B`, zero COFF timestamp, six ordered expected sections, 0x1000/0x200 alignments, 64 MiB stack reserve / 64 KiB commit, nine descriptors / four unique DLLs / 31 named imports, 230 sorted .pdata runtime-function records and 230 distinct Version-1 .xdata records. The artifact predates the current final head and only Stage1 was audited.
- A second false-positive test failure was also isolated: an inherited Stage8C1 source guard expected an older `read_file` bound instruction encoding, not the actual current stack-slot `cmp [rsp+0x40],4194304` emitted by the candidate. `Tests/Test-Stage8C.ps1` was corrected to assert the actual instruction sequence without changing the 4 MiB bound. This source-guard correction is on prior head `de616f71498866f8372d7023928522a1c4dbbbff`.
- To avoid speculative capacity changes, the current Stage1 failure path records the IR builder's error code and AST node in a failure-only process exit: `100000000 + errorCode * 1000000 + (errorNode + 1)`. Current code/test head `d57a70cc56355576925804d898c90dbcf3dad36e` contains this diagnostic mapping. The next Windows Stage8C2 log must be used to decode the failing IR-lowering condition and node, then fix the compiler root cause.
- Stage8C1 exact base preflight remains 4/4 SUCCESS (run IDs 52412984724, 52412984575, 52412985456, 52412985353); final confirmation comments were posted on PR #286 and Issue #8.
- **No Stage8C2 acceptance claim:** four Windows Server 2022 workflows must all conclude SUCCESS on the final documentation-bearing exact HEAD. Then the full Stage0→Stage1→Stage2→Stage3 sequence, bit-for-bit Stage2/Stage3 SHA equality, zero COFF timestamps, positive/runtime-negative/invalid-source parity, and final artifacts must be audited. Download and independently inspect Stage1/Stage2/Stage3 from all four final-head artifacts, reconcile archive/member hashes and manifests.
- **Disposition: DEFER / NOT ACCEPTED.** The native IR-lowering blocker is open. PR #287 must remain OPEN / DRAFT / UNMERGED; no merge, default-branch change, promotion or release. PRs #270–#286 remain untouched.
- This docs update creates another branch HEAD. The four exact-head workflows and artifact audit must be performed against the final documentation-bearing successor, not assumed from prior code/test runs.


### Stage 8C-2 evidence-manifest integrity correction — 2026-12-29

A final audit of the failed-run evidence format found that two empty Stage2/Stage3 SHA strings compared equal and could set `FixedPointSHA256Equal=true` in an early-failure manifest. The test now requires both hashes to be populated before that predicate can be true. The executable manifest also now records each Stage1/Stage2/Stage3 binary immediately after its PE verification, so a later failure retains partial executable evidence instead of incorrectly reporting an empty executable list. This is committed in the code/test lineage at `5b6a54c007ebd15f4d6641ae274dab0ca9073ee3`.

This does not resolve the observed Stage1→Stage2 IR-lowering rejection and produces no fixed-point evidence. The final documentation-bearing HEAD created after this correction must itself receive four exact-head Windows Server 2022 workflow results. Keep Stage 8C-2 **DEFER / NOT ACCEPTED** until the native lowering root cause is fixed, Stage2/Stage3 are emitted with non-empty hashes, their SHA-256 digests match, the full fixture parity suite passes, and final artifacts are independently audited.


### Stage 8C-2 — native String Const emitter bound defect and repair — 2026-12-30

**Disposition: DEFER / NOT ACCEPTED; source correction committed, end-to-end qualification still open.**

The Windows Server 2022 push cumulative run `52775625115`, job `163351315367`, on code/test HEAD `f80dbcad9b5632cdf1ff87474fbaf82793465871` failed at Stage1 → Stage2. It did not time out; Stage1 exited 20. Raw process output identified block 3790, source byte offset 23363, block instruction index 0, opcode 1 (Const), result register 29, result type 2 (String), operand count 0, metaA 128, metaB 1.

Root cause: `Compiler/IrBuilderFull.sharnou` intentionally accepts 512 string-pool entries (`poolIndex < 512`), while the String Const emitter in `Compiler/CodeGenX64.sharnou` rejected metadata indices at 128. The instruction was valid according to the producer's existing pool contract. The repair raises only the emitter-side bound to 512; no verifier/PE acceptance logic or capacity contract is weakened.

Repairs:
- `b807a77400a98bc01adfd264f2ea77afe35f0c08`: synchronize the String Const backend bound with the 512-entry IR pool; restore normal codegen error classification rather than temporary instruction-index encoding.
- `7ed81fc233d20c5fb97022d7955497b0e646b445`: remove temporary codegen diagnostic prints from `Compiler/SharnouStage1.sharnou`; retain stable user-facing codegen failure output/exit 20 and the established IR-lowering exit 18.
- Static scan of the five native compiler modules (builder, verifier, codegen, linker and Stage1 driver) found no temporary codegen diagnostic text, `DBG_`, or `TRACE_` instrumentation. This is static source evidence only.

Exact source-fix HEAD `7ed81fc233d20c5fb97022d7955497b0e646b445` Windows Server 2022 workflow IDs and last observed states at the time of this entry:

| Event | Workflow | Run | Job | State |
|---|---|---:|---:|---|
| Push | Stage 7A | 52783656666 | 163378873560 | IN PROGRESS; combined Stage 7A–8C-1 step FAILURE; independent Stage 8B evidence step running |
| Push | M1–M6 baseline | 52783656771 | 163378822360 | IN PROGRESS; Stage 8C-1 step running |
| PR | M1–M6 baseline | 52783669315 | 163378912362 | IN PROGRESS; Stage 8C-1 step running |
| PR | Stage 7A | 52783669279 | 163381800767 | IN PROGRESS; combined Stage 7A–8C-1 step FAILURE; independent Stage 7D evidence step running |

The combined-step raw logs were not yet downloadable because those jobs remained active. Their failures require completed job logs and independent diagnosis. The 4-run set is not SUCCESS; the Stage 8C-2 fixed-point step and its result have not yet been verified on this source head.

The failing predecessor artifact on run `52775625115` was `18251473583` (504,512 bytes; SHA-256 `f5610e2eba662be950bd5cea7d122e17b690aacb4683d4053d5871fce9d9ab15`). It contained Stage1Compiler.exe but no Stage2Compiler.exe or Stage3Compiler.exe; its manifest correctly left both hashes empty and `FixedPointSHA256Equal=false`.

Remaining acceptance gates: resolve the two combined workflow failures from raw logs; complete all four exact-head Windows runs; establish Stage0 → Stage1 → Stage2 → Stage3; prove non-empty and equal Stage2/Stage3 SHA-256 values; verify positive, invalid-source and runtime-guard parity; independently parse Stage1/Stage2/Stage3 PE32+ headers, sections, imports, relocations, .pdata and .xdata; compare push/PR artifact ZIP payloads; and rerun all four workflows on the documentation-bearing final HEAD. PR #287 remains OPEN / DRAFT / UNMERGED. Default branch and PRs #270–#286 remain unchanged.


### Stage 8C-2 fixed-point result, independent PE audit and fixture-evidence variable collision — 2026-12-30

**Disposition: DEFER / NOT ACCEPTED.** The compiler completed its native bootstrap fixed point on a final-doc-head push run, but the harness failed during positive-fixture evidence collection and has just been repaired. The repaired harness requires a new final-documentation-head Windows qualification.

Run `52788173276` / job `163397215443` tested doc HEAD `f523d38084082feb2fbb58184e81cc48079a8d5e`. Its Stage 8C-2 manifest records 5 passed / 1 failed. Stage0 produced Stage1Compiler.exe; Stage1 generated Stage2Compiler.exe from the complete identical bundle; Stage2 generated Stage3Compiler.exe from that bundle; Stage2 and Stage3 hashes were both `EDD6F0CA832CE828A371DC857359C2C03649AFF05809105EB27B89654A6E1E8C` (1,453,568 bytes each). The downloaded Stage8C2 artifact is ID `18258302374`, 1,237,263 bytes, SHA-256 `fae1ed23d01f090839d67c8c427936dbe06866a2f2fb42e3502bb0eb0b80a21f`.

The exact remaining failure is a PowerShell test harness collision, not a native compiler failure: `Tests/Test-Stage8C2.ps1:395` called `$script:Positive.Add(...)` and Windows PowerShell raised `Collection was of a fixed size`. PowerShell variable names are case-insensitive; top-level fixture arrays `$positive` / `$negative` therefore overwrote the script-scope evidence collectors `$script:Positive` / `$script:Negative`. The same collision would affect negative evidence when execution reached that path. Commit `7c5e906806e421fef4ed5566a9546dd07e27d7a0` fixes the name collision by renaming evidence collectors to `$script:PositiveEvidence` and `$script:NegativeEvidence` consistently across declaration, manifest output and append sites. No compiler/verifier/linker source or PE rule was altered by this harness repair.

Independent binary inspection of the three executable members in artifact `18258302374`:

| Property | Stage1Compiler.exe | Stage2Compiler.exe | Stage3Compiler.exe |
|---|---:|---:|---:|
| Bytes | 2,112,000 | 1,453,568 | 1,453,568 |
| SHA-256 | `9C5658A001D6C560744F8FCE714804E5905781B346C6AD92417188B4B0CC16F4` | `EDD6F0CA832CE828A371DC857359C2C03649AFF05809105EB27B89654A6E1E8C` | same as Stage2 |
| Format | AMD64 0x8664 / PE32+ 0x20B | same | same |
| TimeDateStamp / DllCharacteristics | 0 / 0x8140 | 0 / 0x8140 | 0 / 0x8140 |
| Ordered sections | .text/.rdata/.idata/.reloc/.pdata/.xdata | same | same |
| Alignments | Section 0x1000; file 0x200 | same | same |
| Imports | 9 descriptors / 31 names; no unaligned name RVAs or IAT slots | same | same |
| Relocations | one DIR64 entry | one DIR64 entry | one DIR64 entry |
| Unwind | 256 sorted, non-overlapping .pdata records; 256 Version 1, aligned .xdata records | same | same |

Stage2 and Stage3 were compared as raw file byte arrays and were identical (not only equal hashes). The first positive fixture progressed past the compile, PE-verify, Stage0/Stage1/Stage3 runtime parity and Stage0 clean-exit assertions before the evidence collector threw at line 395. Remaining 3 positive fixtures, runtime-negative checks, negative lexical/syntax/semantic/ownership cases and full manifest completion were not reached; their results are NOT ESTABLISHED.

**Next exact-head requirement:** the collector fix at `7c5e906` must be included in the final documentation-bearing HEAD; all four push/PR Windows Server 2022 workflows must finish SUCCESS on that exact HEAD. Then confirm all positive/negative/runtime-guard parity, final Stage2/Stage3 hash equality, download both final push/PR Stage8C2 ZIPs, record IDs/sizes/SHA-256, byte-compare uncompressed payloads, and independently parse the three final-head PE files. Post the full exact-head result to PR #287 and Issue #8 only after those gates complete. Keep PR #287 OPEN / DRAFT / UNMERGED; default branch and PRs #270–#286 remain unchanged.

## Stage 8C-2 final exact-head technical qualification — 2026-12-30

**Result: TECHNICAL QUALIFICATION PASS; DEFER / NOT ACCEPTED pending owner review.** This supersedes prior Stage 8C-2 pending and failed-harness entries for code/test HEAD `556389d4d692b9eb46cbedccb6367ffe9a7611e8`. PR #287 remains OPEN / DRAFT / UNMERGED.

### Exact-head Windows Server 2022 evidence

All four workflows checked out exact SHA `556389d4d692b9eb46cbedccb6367ffe9a7611e8`; every job completed SUCCESS with zero failed steps:

| Event | Lane | Run | Job | Result |
|---|---|---:|---:|---|
| Push | Cumulative M1–M6 + ABI + Stage 7A–8C-2 | 52821446375 | 163507942356 | SUCCESS |
| Push | Stage 7A–8C-2 | 52821446398 | 163507942677 | SUCCESS |
| PR | Cumulative M1–M6 + ABI + Stage 7A–8C-2 | 52821456362 | 163507975453 | SUCCESS |
| PR | Stage 7A–8C-2 | 52821456008 | 163507973574 | SUCCESS |

Raw job logs confirm Stage 8C-2 fixed point, four positive runtime parity cases, runtime-negative parity and manifest completion. All four manifests report `PASS`, 15 passed / 0 failed / 15 total.

### Fixed-point and test evidence

- Deterministic source closure: 10 modules, 427,153 bytes, SHA-256 `1D21252105365F4DBDDA14A978598C7512A54D21E80534D9820CEDF51310AD56`.
- Stage1Compiler.exe: 2,112,000 bytes; SHA-256 `A98313C6375E176E941F45943436FF6A0761A9ADAE74D5F117DAF36089176361`.
- Stage2Compiler.exe and Stage3Compiler.exe: 1,453,568 bytes each; identical SHA-256 `1653226EF7D8FF48C4C859B56EE2760EB786FE6C1BA9AC230FDAC87E540018C7`; independently compared byte-for-byte.
- Positive fixtures: control-flow/calls, struct/pointer, arrays/slices/strings and logical return values all match Stage0/Stage1/Stage3 output and exit status.
- Runtime-negative guard output and exit parity pass across Stage0/Stage1/Stage3.
- Lexical, syntax, semantic and ownership/borrow invalid inputs fail closed; Stage1/Stage3 rejection output and classified exits match exactly.
- Stage1→Stage2 and Stage2→Stage3 compile stdout is the 35-byte canonical success line; stderr is empty for both invocations.

### Four artifact ZIPs and independent payload reconciliation

All four Stage8C2 artifacts contain 107 members and are 1,275,086 bytes each:

| Run | Artifact ID | ZIP SHA-256 |
|---:|---:|---|
| 52821446375 | 18272252288 | `334102bce1eab35b3110f61db323fb628e2c51487680d9f5d67b99d8557253a5` |
| 52821446398 | 18272152181 | `db2f2debd77157c6d00c4f36656eae376bc1ccb350fc8f3c34be6a41059f7fb4` |
| 52821456362 | 18272008118 | `2a1edea5651b778d4e2e52e369b47e984f430cb3b0097252a7db13a5da27b5ff` |
| 52821456008 | 18273830438 | `816bec34ddea8a4ce065f56ed9244ce67fde6ca097fd319b11f63c6372f7bec6` |

ZIP hashes vary, but the member-name sets and all 107 uncompressed payloads are byte-identical across all four archives.

### Independent executable PE audit

All three final-head executables passed independent parsing: AMD64 `0x8664`, PE32+ `0x20B`, exact ordered sections `.text/.rdata/.idata/.reloc/.pdata/.xdata`, zero TimeDateStamp, DllCharacteristics `0x8140`, section/file alignment `0x1000/0x200`, nine import descriptors / 31 named imports across KERNEL32.dll, USER32.dll, D3D11.dll and DXGI.dll, 8-byte-aligned ILT/IAT, DIR64 relocation, 256 sorted non-overlapping `.pdata` records and 256 aligned Version 1 `.xdata` records. All three images use 64 MiB stack reserve / 64 KiB commit. Stage2 and Stage3 are bit-for-bit identical.

### Scope and remaining governance gate

The native String Const emitter bound was synchronized with the 512-entry IR string pool; temporary Stage1 diagnostics/traces were removed. The separate runtime-guard test contract was corrected to expect the observed Stage0-compatible exit status 1. No IR verifier, PE verifier, linker validation or PE acceptance criterion was weakened.

**Disposition remains DEFER / NOT ACCEPTED pending owner review.** This documentation update creates a successor HEAD, which must receive four new exact-head Windows Server 2022 SUCCESS runs and its own artifact audit. Keep PR #287 OPEN / DRAFT / UNMERGED. Do not modify the default branch or PRs #270–#286.

## Milestone 9A — Named PE/IR Architecture Functions and Native JIT/AOT

**Status: IN PROGRESS — DEFER / NOT ACCEPTED.** Draft PR #288 (`milestone-9a-jit-aot-pe-modules-20261231`) is stacked directly on the verified Stage8C2 fixed point `14ef20c112c62cf14780375d84334f2f9f93ddca`, targets `stage8c2-selfhost-bootstrap-20261229`, and must remain OPEN / DRAFT / UNMERGED.

Implemented in the candidate branch:
- Stage0 named typed-IR, unwind, import-resolution and import-table functions, AOT default and host-side native JIT runtime.
- Self-hosted named verifier/unwind/import/linker entry points and Stage1 `--emit-mode=aot|jit` parser.
- `Tests/Test-Milestone9A.ps1`, integrated in `Test.ps1` and both Windows Server 2022 workflows.
- The self-hosted IR workspace has been expanded from 256 to 320 function records with all subsequent workspace offsets, capacity guards, and dependent Stage1/codegen/PE/JIT buffers synchronized. The test suite asserts this contract.

**Known blocking gap:** `Compiler/JitRuntime.sharnou` still contains a fail-closed placeholder; self-hosted Stage3 JIT execution does not exist. A JIT request exits 22 and refuses AOT fallback. Stage3 native JIT parity is therefore DEFER and Milestone 9A cannot be ACCEPTED.

**Observed CI regression and source correction:** exact candidate `f7bccacb233430a7719ba323e2e678ea48486df0`, cumulative push run `52868783389` / job `163668645710`, failed Stage8C2 self-hosting: Stage1→Stage2 exited 18 with generic IR-lowering failure. Its eleven-module bundle had 267 function declarations, exceeding the fixed 256-entry self-hosted function table (the insertion guard rejects at index 256, error 238). Follow-up commits expanded the function capacity to 320 and shifted downstream workspace regions by 1,280 Int64 cells; workspace length is now 3,251,776 cells. The latest code/test candidate before this documentation append was `27292d25942442a88408ae4ef0f0b15b9da67a99`. This correction still requires exact-head Windows proof.

This documentation update creates a new qualification target. Run and audit all four exact-head Windows Server 2022 jobs (push cumulative, push Stage7A lane, pull_request cumulative, pull_request Stage7A lane) on the documentation-bearing HEAD. A prior SHA's SUCCESS, cancelled or in-progress workflow does not qualify the new HEAD. Require Stage8C2 bootstrap fixed point, Stage0/Stage3 AOT and Stage0 JIT parity, byte-identical Stage2/Stage3 compiler binaries, zero failing inherited tests, and independent PE/JIT artifact audit. Stage3 JIT remains a recorded defer even after the other checks pass.

No source-level or CI-only declaration is an acceptance decision. Keep disposition DEFER / NOT ACCEPTED pending complete inspected outputs and owner review. Do not merge or modify the default branch or PRs #270–#287.

### Current import-resolution refinement

At candidate source/test HEAD `5b631af5e474971edbd87ed13970f22c877a0cc1`, the self-hosted PE import resolver checks all 31 supported named imports against their exact per-DLL/group/index allowlist; checks canonical DLL-name record offsets and zero descriptor timestamp/forwarder fields; bounds Hint/Name records; and verifies ILT/IAT alignment. The Stage0 JIT negative suite mutates a valid imported symbol to a deliberately unresolved name and expects loader rejection. The KERNEL32.dll NUL-inclusive string-bound check was corrected.

This is not qualification evidence until the Windows Server 2022 tests complete and artifacts are independently examined. The next documentation-bearing HEAD is the qualification target. Self-hosted Stage3 native JIT remains unimplemented and therefore DEFER / NOT ACCEPTED.

### IR workspace direct-offset correction

The 320-function workspace expansion also required shifting direct arithmetic references, not just slice boundaries. At source HEAD `c5a2b3024832b4c5e3f8cc29a6778008ed3ccc3e`, all eight dynamic direct-address reference patterns in `IrBuilderFull.sharnou` were shifted to match the new workspace layout. A recursive scan across all self-hosted compiler modules found no remaining legacy workspace base expressions, old slice boundaries, or old workspace-length guard. This is a code-inspection check only and is not a substitute for Windows Server 2022 qualification.


### Stage0 script-integrity, content-addressed cache, and standalone game AOT

The Stage0 source was normalized to one coherent script body at candidate HEAD 5563b45f4f076fdab463044f07227c5f2c4a9539; the four requested architecture functions and the cache identity helper each occur exactly once. A supplementary JIT-CACHE mode keys normalized module closure + compiler build SHA-256 + target, writes a typed-IR JSON / native PE / manifest triplet with bound hashes and lengths, revalidates them on warm hits, and executes the cached image through the existing Stage0 native JIT loader. This is an acceleration/cache mode, not the required self-hosted Stage3 native JIT implementation.

Tests now include byte-level Stage2/Stage3 fixed-point validation, cache cold/hot parity and manifest integrity, and a standalone game-loop AOT source compiled by Stage0 and Stage3 with PE section/import/unwind inspection and runtime stdout/exit parity.

The outstanding blocker is unchanged: Compiler/JitRuntime.sharnou is an explicit Stage3 native-JIT fail-closed stub (exit 22, no AOT fallback). Keep this milestone DEFER / NOT ACCEPTED. The candidate HEAD and this documentation-bearing successor require four exact-head Windows Server 2022 runs and independent artifact audit before any technical qualification statement.


### Milestone 9A — Stage0 host JIT cache and standalone game AOT status (2026-12-31)

Candidate source/test HEAD prior to this docs update: `25d26be8a104bb01e317734349ce913e2f8ece01`; PR #288 is stacked on Stage 8C-2 `14ef20c112c62cf14780375d84334f2f9f93ddca` and must stay OPEN / DRAFT / UNMERGED.

Stage0 exposes AOT, in-memory native JIT and a content-addressed JIT-CACHE path. The cache key commits to normalized source/module closure, Stage0 compiler build SHA-256 and emit target. A cache miss stores and executes a zero-timestamp AMD64 PE together with verified SharnouIR.v2 JSON and a hash/length-bound manifest. A hit checks all three artifacts, re-verifies typed IR/import contracts, skips lowering/codegen/linking, and executes the cached PE. The common import-set binding now also covers AST-free typed-IR compilation; both compiler paths verify typed IR before resolving imports.

The test suite adds cache miss/hit parity and identity assertions; Stage0/Stage3 standalone game-loop AOT compilation and native execution; six-section PE, import descriptor, unwind fingerprint, and raw Stage2Compiler.exe/Stage3Compiler.exe SHA-256 checks. These are implementation/test additions, not yet a qualification result.

At this update, source HEAD `25d26be8a104bb01e317734349ce913e2f8ece01` had four pending Windows Server 2022 workflows with no jobs assigned (push cumulative `52875354340`, push Stage7A `52875354287`, PR cumulative `52875361809`, PR Stage7A `52875361758`). The docs commits that follow create a new HEAD; all four workflows must be re-run and independently audited against that final exact SHA. Earlier-head passes/failures are not substitutes.

**Blocking issue remains:** `Compiler/JitRuntime.sharnou` does not implement self-hosted Stage3 native JIT and exits 22 without AOT fallback. Disposition remains DEFER / NOT ACCEPTED. Do not mark Milestone 9A accepted until the Stage3 JIT path is implemented and exact-head Windows evidence is inspected. No merge/default-branch change is authorized.


### Milestone 9A inherited Stage 8B / 8C-1 failure diagnosis — 2026-12-31

Code candidate before this documentation update: `1bd0889766904c20c32012ca09327e800cd4420f`; PR #288 remains stacked on verified Stage 8C-2 `14ef20c112c62cf14780375d84334f2f9f93ddca`.

Root cause in `Compiler/IrBuilderFull.sharnou`: `Stage8BFullSetCurrent` and `Stage8BFullLowerBranchCondition` used base offset 6464 for the current function record's field 15. The function table actually starts at workspace offset 64; 6464 starts the block table. Both current-block accesses now use `workspace[64 + fnIndex*20 + 15]`. The incorrect write left the current block as -1; instruction emission then failed, producing the retained generic Stage8B lowering code 274 and Stage8C-2 alloca code 231.

Root cause in `Tests/Test-Stage8C.ps1`: static source-pattern assertions still expected the old IR workspace dimensions. They now assert the actual 3,251,776-value workspace and current instruction/register/struct/field ranges. Register and instruction limits, PE validation, verifier checks and ABI assertions are unchanged.

The Stage3 native JIT/JIT-cache gap remains blocking: `Compiler/JitRuntime.sharnou` still refuses execution with error 901, and Stage1 JIT exits 22. The Stage0 host JIT/cache implementation is not equivalent to a self-hosted Stage3 loader. No Stage3 JIT success is claimed.

**Disposition: DEFER / NOT ACCEPTED.** Exact-head Windows workflows and artifacts must be inspected on the final documentation-bearing commit. PR #288 must remain OPEN / DRAFT / UNMERGED.


## PR #288 fast-forward consolidation and Milestone 9A requalification — 2026-12-31

PR #288's 34-commit Milestone 9A stack was fast-forwarded directly onto `stage8c2-selfhost-bootstrap-20261229`. The branch advanced from Stage 8C-2 `14ef20c112c62cf14780375d84334f2f9f93ddca` to consolidated HEAD `4a77706bada123f31e50916d0c4060c57e606a92`; this is a non-forced fast-forward. PR #287's original base remains `stage8c1-selfhost-codegen-pe-20261225` at `b8c6b2a77fc280ea14ba7ccac4e2cb2421022a17`. PR #288 is CLOSED / MERGED as a consequence of its head becoming an ancestor of the target branch. The source branch `milestone-9a-jit-aot-pe-modules-20261231` still exists because the available GitHub actions do not expose branch deletion.

PR inventory verification: PRs #270–#278 and #280–#287 are OPEN / DRAFT / UNMERGED. PR #279 returned GitHub 404 and could not be verified as an extant PR. No default-branch or PR #270–#286 changes were made.

The original Stage 8C-2 base `14ef20c112c62cf14780375d84334f2f9f93ddca` did have four green Windows Server 2022 lanes: push cumulative `52836845225`, push Stage7A `52836845149`, PR cumulative `52836856688`, and PR Stage7A `52836856733`. Those runs do not qualify the later consolidated head.

### Exact consolidated HEAD workflow results

All four requested lanes were triggered against `4a77706bada123f31e50916d0c4060c57e606a92` on PR #287:

| Lane | Run | Job | Result at this snapshot |
|---|---:|---:|---|
| Push Stage7A lane | 52886910558 | 163729228693 | IN_PROGRESS; combined Step 5 failed; independent Stage8C2 Step 11 running |
| Push cumulative M1–M6 + ABI + Stage7A–9A | 52886910503 | 163729228784 | FAILURE; Stage8C2 Step 17 and Milestone9A Step 18 failed |
| PR cumulative M1–M6 + ABI + Stage7A–9A | 52886914638 | 163729241505 | FAILURE; Stage8C2 Step 17 and Milestone9A Step 18 failed |
| PR Stage7A lane | 52886914619 | 163729241203 | IN_PROGRESS; combined Step 5 failed; independent Stage8C2 Step 11 running |

The cumulative runs' exact failure is reproducible: Stage0 produced Stage1Compiler.exe and the PE verifier accepted it, but Stage1Compiler.exe -> Stage2Compiler.exe returned exit code 1 with no stdout/stderr and emitted no executable. The dependent Milestone9A test then failed before its Stage3 tests because Build/Stage8C2Evidence/Stage3Compiler.exe did not exist. This does not identify the underlying Stage1 runtime trap; the code-level root cause remains undiagnosed.

The combined Stage7A lane Step 5 failed on both push and PR. In both lanes, the independently executed Stage8C1 test subsequently passed and Stage8C2 testing was still running at the time of this snapshot. No full 4-of-4 green claim is made.

### Artifact audit summary

The PR cumulative Stage8C2 artifact (run 52886914638, artifact 18297943475; ZIP size 527,459 bytes; SHA-256 `90DFE2FC67FB769FBF8AEA08B5F065728922BEE4CF7F904E926EB7354D53C752`) contains a valid AMD64 PE32+ Stage1Compiler.exe (2,216,960 bytes; SHA-256 `D71721F9C4AEED1AA6A5838B4296F89AF6A66E58D3478FC2D6C92FCCE0D300B4`), with timestamp zero, six sections, nine import descriptors / 31 named imports, a DIR64 relocation, 270 .pdata rows, and version-1 .xdata records. Its deterministic 11-module import-free source bundle is 444,917 bytes; SHA-256 `B668538CF160A77FDDAAC6D4EA86C090325FB8AB4C3541796ECC08179C7B5717`. The bootstrap manifest records 2 PASS / 1 FAIL; Stage2/Stage3 binaries were not emitted.

The Stage8B artifact (run 52886914638, artifact 18297659365) reports 41/41 PASS. Stage1MiddleEnd.exe is AMD64 PE32+, six sections, nine import descriptors / 31 named imports, a DIR64 relocation, and 212 .pdata rows with bounded version-1 .xdata. Independent static parsing covered 113 PE candidates across the inherited Stage7B/7C/7D/7E/8A/8C1/8B/8C2 archives; malformed negative-PE fixtures were counted as expected negatives rather than normal executable failures. These static/Stage8B/Stage8C1 results do not turn the failed bootstrap run green.

### Stage3 JIT/JIT-cache blocking gap

The self-hosted `Compiler/JitRuntime.sharnou` remains an error-901 fail-closed placeholder. Stage1 `--emit-mode=jit` still exits 22; `--emit-mode=jit-cache --cache-dir` is not implemented. Stage0's PowerShell/.NET native JIT and cache are not Stage3 native execution. No Stage3 memory allocation, import binder, DIR64 in-memory relocation, dynamic unwind registration, indirect ABI invocation, native content-addressed cache, cache tamper rejection, or Stage3 JIT parity has been qualified. Tests did not reach Stage3 because Stage1 -> Stage2 failed first.

**Disposition: DEFER / NOT ACCEPTED.** No compiler source code was changed in this consolidation update. Do not promote or merge PR #287. Keep PR #287 OPEN / DRAFT / UNMERGED for owner review. Final documentation-head workflows must be launched and their logs/artifacts inspected; these pre-documentation runs cannot qualify a later docs-bearing SHA.


### 2026-12-31 — Milestone 9A Stage1 capacity correction and skill gates

**Current PR:** #287, OPEN / DRAFT / UNMERGED, branch `stage8c2-selfhost-bootstrap-20261229`; base Stage8C1 `b8c6b2a77fc280ea14ba7ccac4e2cb2421022a17`.

**Root-cause correction:** the 11-module import-free compiler closure contained 269 function declarations. The Stage1 code generator's `functionOffsets` array held 512 Int64 entries while each function consumes two offsets, so its practical capacity was 256 although the backend contract permitted 320. The Stage0 → Stage1 → Stage2 exit 1 was explained by this mismatch. Commit `5843adadc4406986176ad814c5acfebe99ccdd9b` increases Stage1 and backend capacity to 640 entries, adds a pre-write 2-slot bounds guard, synchronizes JitRuntime's bound, and enforces Stage0's 319-declared-plus-synthetic-entry ceiling. This is not yet runtime-qualified.

**Regression lock:** commit `d4b4975ebd2a0265fa85707d74fd67ef1127dfdc` adds `REG-20261231-FUNCTION-OFFSET-257`, its 257-function source reproducer, and execution/PE-verification in Stage8C2 tests.

**Engineering-skill gates:** five specifications and `Tools/Invoke-CompilerSkills.ps1` are installed and wired into `Test.ps1` and both Windows workflows. The 5/5 runtime result is still unverified. The latest workflow shell/harness PowerShell 7 correction is commit `f66c6a77e023e017f95f5fe5f2294aec794e4288`.

**Exact-head Actions state at the last poll before this docs commit:** PENDING / no jobs yet for push M6 run 52898185647, push Stage7A run 52898185639, PR M6 run 52898190301, and PR Stage7A run 52898190298. These are not PASS evidence. All four lanes must be repeated on the final documentation-bearing SHA and every step/artifact independently inspected.

**Blocking scope:** self-hosted Stage3 native JIT and JIT-CACHE remain NOT IMPLEMENTED. `Compiler/JitRuntime.sharnou` retains error 901 / exit 22. No Win64 executable-memory allocation/protection, symbol binding, in-memory relocation/IAT resolution, dynamic unwind registration, direct ABI entry invocation, or content-addressed Stage3 cache has been qualified. Stage0's host JIT/cache and AOT outputs are not substitutes.

**Disposition: DEFER / NOT ACCEPTED.** No milestone acceptance, promotion, merge, or default-branch action.

### Stage3 cache-mode fail-closed regression added — 2026-12-31

Commit `dc135934598b346ca72b3d717a2e4485d123ab2b` extends `Tests/Test-Milestone9A.ps1` to invoke the self-hosted Stage3 compiler using `--emit-mode=jit-cache --cache-dir <isolated-dir> <source>`. Because this backend mode is not implemented, the required current behavior is a non-zero rejection with no cache output/artifacts. The test records this as DEFER rather than misrepresenting a cache hit/miss. This adds the missing explicit fail-closed cache-mode check; it does not implement Stage3 JIT-cache functionality.

The previous four Actions runs for documentation SHA `eb15bad0de8708db195251dcb6fc80829c5b2673` do not qualify this new code head. This addendum is on a new source head, and the following documentation commit creates another final HEAD; only four runs at that final documentation-bearing SHA can qualify the branch.



## Milestone 9A Stage3 native JIT implementation audit — 2026-12-31

**Audit target:** `Sharnou/Sharnou-Compiler`, branch `stage8c2-selfhost-bootstrap-20261229`, exact source HEAD `734c61594fd9e08f08fa8cf5a85076296fc78651`; PR #287; original base `stage8c1-selfhost-codegen-pe-20261225` @ `b8c6b2a77fc280ea14ba7ccac4e2cb2421022a17`.

### Four exact-head Windows Server 2022 workflow observations

All four requested runs point to the exact audit HEAD above:

| Lane | Run | Job | Last observed state |
|---|---:|---:|---|
| Push M6 baseline | 52898759859 | 163770206560 | IN_PROGRESS; no failed steps observed; independent Stage 8A verification active |
| PR M6 baseline | 52898765106 | 163770222118 | IN_PROGRESS; no failed steps observed; independent Stage 7D verification active |
| Push Stage 7A | 52898759916 | 163770205021 | IN_PROGRESS; combined step 5 failed; independent Stage 8B verification active |
| PR Stage 7A | 52898765124 | 163770221191 | IN_PROGRESS; combined step 5 failed; independent Stage 8B verification active |

For the two Stage 7A runs, the failed step is `Execute Stage 7A / 7B / 7C / 7D / 7E / 8A / 8B / 8C-1`. The job-level workflows had not completed at the last poll. GitHub's job-log endpoint returned `BlobNotFound` while those jobs were still active, so the failure's root cause is not yet established. Do not report these runs as final failures or as successes, and do not perform a speculative source repair. No artifacts had been published at the time of inspection. The four exact-head runs do **not** establish 4-of-4 SUCCESS.

### Native JIT and API wiring: repository state found

Static inspection of the current source found the requested implementation is still absent:

- `Compiler/JitRuntime.sharnou` checks basic buffer capacities, then sets error 901 and returns false. It has no native execution path.
- `Compiler/SharnouStage1.sharnou` recognizes AOT and JIT modes only. A valid `--emit-mode=jit` request that reaches the JIT stub exits 22; `--emit-mode=jit-cache --cache-dir` is not parsed or implemented.
- `Compiler/PeLinker.sharnou` hardcodes nine import descriptor groups and 31 named imports; its import resolver validates this fixed surface.
- `Stage0/SharnouCompiler.ps1` likewise constrains its import resolver to nine descriptor sets and its runtime import map to the existing 31 names.
- The eight requested APIs — `VirtualAlloc`, `VirtualProtect`, `VirtualFree`, `FlushInstructionCache`, `LoadLibraryA`, `GetProcAddress`, `RtlAddFunctionTable`, and `RtlDeleteFunctionTable` — are not wired through the requested Stage0 built-in/signature/IR/codegen/import path or the corresponding self-hosted Sema/IR/codegen/PE-linker path.
- `Tests/Test-Milestone9A.ps1` still tests Stage3 JIT as a fail-closed placeholder (exit 22) and Stage3 JIT-cache as a negative unsupported-mode request. These tests cannot be relabeled positive without implementing and running the native path.

The Stage0 PowerShell/.NET host-side `Stage0/NativeJitRuntime.ps1` is not a Stage3 implementation and does not satisfy the zero-PowerShell requirement.

### Engineering disposition and change boundary

A real Stage3 JIT still requires a shared in-memory image layout, checked RVA/section mapping, DIR64 relocation, per-image IAT binding through loaded modules and symbol resolution, writable-to-executable protection transitions, instruction-cache flushing, dynamic `.pdata` registration/cleanup, Win64 entry invocation and a controlled exit bridge. The linker currently exposes a file-writing PE path rather than a qualified in-memory JIT image contract. The native JIT-cache additionally needs deterministic identity generation, a content-integrity manifest, cache-hit verification, cache-miss PE emission and native execution. Those operations were not implemented or runtime-tested in this audit.

No compiler source, code generator, linker, JIT runtime, CLI, or test source was modified. No speculative code was pushed. This status entry and the PR/Issue #8 comments record the incomplete state only.

**Disposition: DEFER / NOT ACCEPTED.** Stage3 JIT/JIT-cache, the eight Win64 API integrations, 11-module Stage2/Stage3 fixed point on this candidate, 5/5 skill runtime evidence, final exact-head workflow qualification and independent artifact audit remain unqualified. PR #287 remains OPEN / DRAFT / UNMERGED. The default branch and PRs #270–#286 remain untouched.

The documentation-only commit containing this audit creates a new HEAD; the four runs above apply only to `734c61594fd9e08f08fa8cf5a85076296fc78651`. The new documentation-bearing HEAD requires its own four exact-head Windows Server 2022 workflow results and artifact inspection.


## 2027-01-01 — Issue #8 / PR #287 Stage8C2 semantic rejection and ABI correction

**Disposition: OPEN / DEFER / NOT ACCEPTED.** Work is confined to the existing PR #287 branch `stage8c2-selfhost-bootstrap-20261229`; no new PR was created and no default-branch or PR #270–#286 changes were made.

The 11-module bundle from run `53004086158` (512,223 bytes; SHA-256 `e650c38248c27e44b1c9d664adca9e930719eefac478a05353ffca67367c1249`) exposed a Sema type-domain defect. `Compiler/JitRuntime.sharnou` first uses `VirtualFree(base,0 as UInt64,32768 as UInt32)` at byte offset `484350` (the `0 as UInt64` cast begins at `484367`). `Stage8BSemaNumeric` previously excluded UInt64 semantic type code 12, causing the cast check to reject it (error 49 inferred from source; original run did not contain failure-only diagnostics). The Win64 Sema API map additionally treated SIZE_T/DWORD parameters as signed Int64/Int32. The source now includes UInt64 in numeric and 8-byte layout semantics, uses correct primitive widths/alignments, and maps the Win64 APIs to their declared unsigned types while preserving pointer types and strict argument checks.

The same branch also corrects the subsequent Stage0 blockers found by CI: process API builtin registry entries were missing; Stage1 passed Byte pointers where Win64 APIs require Ptr<UInt8>; and Stage1 allocated an unsupported UInt32[] buffer. These were fixed by registering the five existing process API specs, using UInt8 buffers with explicit byte conversion, and passing a scalar UInt32 address to GetExitCodeProcess. The Stage8C2 test oracle had a stale signed-Int32 expectation for RtlAddFunctionTable EntryCount; it now expects DWORD/UInt32.

The intermediate Windows artifact for candidate `0abd16708d7c1973e900ff1f236b9d7af24a748f` recorded 5/7 Stage8C2 checks PASS and two failures: unsupported UInt32[] allocation and the stale RtlAddFunctionTable test expectation. Both were corrected in later commits. This artifact is diagnostic, not qualification.

Compiler-pass guardrails were added to `Tools/Invoke-CompilerSkills.ps1`: Stage1 and Stage0 ordering checks plus static rejection of GUI/windowing calls and editor/view-state coupling in compiler-pass modules. Stage0's legacy host still performs some type/scope/ownership checks during AST construction; a fully separate AST semantic pass remains a known architectural limitation and is not represented as complete.

**Remaining qualification gates:** all four Windows Server 2022 workflows must succeed with zero failed steps on the final documentation-bearing HEAD; verify Stage2/Stage3 bit-for-bit fixed point; prove positive/negative Stage3 JIT and JIT-cache execution, CACHE_MISS/CACHE_HIT and tamper rejection; verify standalone Game AOT; run five skills 5/5 and all inherited suites; download and independently audit raw PE/JIT/cache/bootstrap artifacts. Stage3 JIT/JIT-cache and final exact-head qualification remain unverified. Keep PR #287 OPEN / DRAFT / UNMERGED.


## Correction — Stage3 JIT/JIT-cache source implementation on PR #287 (2027-01-01)

Historical 2026-12-31 audit entries refer to earlier source heads. The current PR #287 source does contain a native Stage3 JIT implementation: `Stage9AJitExecuteNative` performs in-memory PE section mapping, DIR64 relocation, Win64 import resolution/binding, `RtlAddFunctionTable` registration, executable/read-only protection changes, instruction-cache flushing, entry invocation through `sh_jit_invoke`, and cleanup. Stage1 wires `--emit-mode=jit` to this function.

Stage1 also parses and implements `--emit-mode=jit-cache --cache-dir`: source/compiler/target identity hashing, PE and manifest validation, native CACHE_MISS/CACHE_HIT markers, cache-miss PE/manifest generation and read-back verification, cached executable launch with inherited standard handles, and fail-closed tamper rejection. `Tests/Test-Milestone9A.ps1` contains positive/negative runtime coverage for these paths plus standalone Stage3 Game AOT.

**Current distinction:** implementation and test code are present; Windows runtime qualification and independent artifact audit are still pending. Do not describe the current source as lacking the JIT/JIT-cache implementation, but do not claim those features PASS until the exact documentation-bearing HEAD completes all four Windows Server 2022 workflows and the raw PE/JIT/cache/bootstrap artifacts are inspected. Disposition remains DEFER / NOT ACCEPTED.


### Final source delta before documentation snapshot — 2027-01-01

The Stage1 `CreateDirectoryA` call now uses a null-terminated UInt8 buffer copied from the Byte CLI slice, preserving the exact Ptr<UInt8> Win64 ABI. The compiler-skills guard now checks Stage0's last execution-site occurrences for the verifier/import/PE emitters; static review confirms monotonic Stage0/Stage1 pass order and no GUI/windowing call or editor-state token in the 11 compiler pass modules. Stage0's emitted game-window APIs remain target-program backend code generation, not editor coupling.

Source candidate before this documentation snapshot: `fadb1783b430aaa3f65f6a3becaf97aa0faf9bb7`. Four pre-documentation exact-head workflows are pending and cannot qualify the final documentation-bearing HEAD. Fresh 4-of-4 Windows Server 2022 SUCCESS with zero failed steps, followed by independent raw artifact audit, is still required. DEFER / NOT ACCEPTED.
 
## 2027-01-02 — Milestone 9B shader compilation and GPU pipeline blockers (PR #287)

Status: OPEN / DEFERRED / NOT ACCEPTED  
Repository branch: stage8c2-selfhost-bootstrap-20261229  
PR #287: OPEN / DRAFT  
Base: b8c6b2a77fc280ea14ba7ccac4e2cb2421022a17

### Implemented candidate surface

The candidate branch adds the twelfth self-hosted module, Compiler/ShaderCompiler.sharnou; Stage0 shader host integration; real d3dcompiler_47.dll D3DCompile binding and DXBC container checks; DXC executable/compiler-DLL discovery with explicit DXC_UNAVAILABLE reporting; a D3D11 WARP constant-buffer allocation path; fixed canonical VS/PS/CS HLSL and SPIR-V 1.3 proof modules; CBuffer packing and padding calculation; Milestone 9B test wiring into Test.ps1 and both Windows Server 2022 workflows. A PowerShell 7 Reflection.Emit assembly creation incompatibility was corrected. The earlier Milestone 9A bare sh_process_exit fixture parse defect and compiler-skills automatic $Args collision were also corrected on the PR branch.

### Blocking gaps

1. ShShaderEmitHlsl and ShShaderEmitSpirv still select fixed canonical stage templates. They do not lower arbitrary ShaderModule, interface, CBuffer, resource-binding and ShaderOperation records. Inline shader declarations are not connected to the language frontend.
2. The SPIR-V templates are deterministic checked-in proof streams, not a general instruction builder over typed Shader IR. Current tests establish header, word-boundary, execution-model, selected opcode and selected decoration properties; they do not constitute full independent SPIR-V semantic validation for arbitrary modules.
3. Stage3 CBuffer evidence omits field/type names from its binary metadata. The test-side reader injects expected field names, so identical Stage0/Stage3 names-and-types reflection is not demonstrated. Stage0 reflection is JSON-input-driven rather than automatically derived from arbitrary Sharnou struct declarations.
4. WARP evidence currently targets ID3D11Buffer constant-buffer allocation only. It does not demonstrate creation and execution of the vertex, pixel and compute shader objects as a complete GPU pipeline.
5. DXIL availability and authentic compiler output must be established from final Windows runner artifacts. A source-level detection function or DXC_UNAVAILABLE branch is not runtime evidence.
6. Final documentation-bearing HEAD still requires all four workflows to complete successfully and zero failed steps, followed by artifact downloads and independent PE/import-table, bootstrap hash, native JIT/JIT-cache, AOT, DXBC/DXIL/SPIR-V and WARP evidence audit.

### Evidence handling

The completed 1a552dfe exact-head workflow logs were inspected. All four reproduced the Milestone 9A undeclared sh_process_exit fixture parse failure; the source grammar issue was repaired without weakening the positive-PID JIT assertion. The compiler-skills ProcessStartInfo call was changed to an explicit ArgumentList. The later c1663c0 source checkpoint's four workflow runs remained pending and had no available jobs or artifacts at the last poll; that checkpoint is not the final documentation-bearing HEAD.

### Acceptance gate

Keep this issue open. Disposition is DEFER / NOT ACCEPTED until the typed Shader IR is connected to the emitters, Stage0/Stage3 CBuffer reflection carries the same actual names/types/offsets/sizes/padding, final exact-head 4/4 Windows Server 2022 runs succeed, and the raw uploaded artifacts are independently audited. A green aggregate workflow alone does not close this issue.


## Milestone 9B blocker refresh — 2027-01-02 (PR #287)

Tracking location: [PR #287](https://github.com/Sharnou/Sharnou-Compiler/pull/287), OPEN / DRAFT / UNMERGED; [live session issue #8](https://github.com/Sharnou/Sharnou-Compiler/issues/8). Existing branch only: `stage8c2-selfhost-bootstrap-20261229`; base remains `b8c6b2a77fc280ea14ba7ccac4e2cb2421022a17`.

### Corrected source checkpoint and CI failure

Prepared commit `5119c9760f276e334296f1b9eb69b12ceb1b8696` is now on the PR branch. It adds shader annotation token/parser/Sema support, a typed SSA append/graph validator, repairs the Stage0/Stage3 unwind semantic-fingerprint comparison, and fixes Byte casts in the Milestone 9B driver. It does not implement AST-body-to-SSA lowering.

Windows Server 2022 run-step summaries for that exact commit showed Stage8A failures. Static source/test comparison identified a matching oracle inconsistency: the self-hosted lexer now recognizes `@` as a token for shader annotations, while Stage8A's negative expression fixture still expected a lexical rejection. The raw job logs were not available while those jobs were still active, so this is a source-supported diagnosis rather than a confirmed log-level root cause. The fixture and Stage0 token-kind map were corrected in commit `4bfdf60f26a71d075e8d02740ed8c540d474efd1`. The exact-head workflows for that correction were queued/pending at the last pre-documentation poll; no passing result is inferred.

### Blocking items (all remain open)

- **AST lowering:** parse/Sema annotate functions, but neither Stage0 nor Stage3 currently lowers annotated function-body AST nodes to typed `ShaderOperation` records. Existing SSA checks exercise manually appended records.
- **HLSL/DXBC and SPIR-V:** `ShShaderEmitHlsl` emits fixed stage templates and `ShShaderDecodeSpirvBase64` decodes fixed Base64 proof modules. There is no general traversal of module declarations, interface semantics, cbuffer bindings, resource bindings, or arbitrary SSA operations. The Stage0 D3DCompile host is a real host compiler for supplied HLSL, but it does not transform arbitrary ShaderModule records into HLSL. DXIL must remain genuine DXC output only; otherwise report `DXC_UNAVAILABLE`.
- **CBuffer metadata parity:** reflection is input-array/JSON driven, not derived from real Sharnou struct declarations. The test still injects field names and types and uses fixed expected offsets/sizes/padding. No identical self-describing Stage0/Stage3 output has been proven.
- **GPU execution:** current WARP evidence is constant-buffer allocation only. Full VS+PS render-target drawing and exact RGBA staging readback, plus CS UAV dispatch and staging-buffer readback, are not implemented/proven.

### Qualification gate

All four exact-head Windows Server 2022 lanes must finish SUCCESS with zero failed steps on the final documentation-bearing commit. Inspect each job step, download and independently examine raw artifacts, validate PE/JIT/cache/bootstrap evidence, confirm Stage2Compiler.exe and Stage3Compiler.exe SHA-256 equality, confirm compiler skills 5/5, and compare uncompressed payloads across push and PR ZIP artifacts. Runs on older source or documentation commits are not substitutes. Keep this issue OPEN and disposition **DEFER / NOT ACCEPTED** until all four engineering gaps and output-based acceptance criteria are satisfied.


## 2027-01-02 — PR #287 source-reflection and CI repair checkpoint

The branch now has a partial source-AST CBuffer reflection path: `Compiler/ShaderSourceReflection.sharnou` parses Sharnou source with the self-hosted lexer/parser/Sema, locates a struct AST node, obtains natural source struct/field layout, and serializes SHCB v2 field names, source-type/HLSL-type strings, source offsets/sizes, HLSL offsets/sizes, padding and aligned total. Stage0 also exposes source-based reflection; the Stage0 and Stage3 Milestone 9B test compares their field metadata and output hashes.

This is not the full acceptance surface. The Stage3 SHCB implementation remains limited to one struct per source file and scalar 32-bit `Integer`, `Int32`, `UInt32` and `Boolean` fields. Vector/matrix/fixed-array declarations, array counts and 16-byte array strides are not exercised. A type-code bug that had mapped `Int32`/ `UInt32` incorrectly was corrected in commits `5a2a11273fdceb959d7d35ade230d4fe22967620` and `468d0d3fc50bba57fb8e845b04f4d2f5c03d6d22`; exact-head Windows verification is pending.

The Stage8C2 test's annotation-position negative case was corrected in `818469672b07b76b2de80f093fa5eee934607608`: `@` is now a valid token for `@shader`, while a bare `@` in an expression is rejected at syntax phase, exit 16. The prior Windows raw log showed exit 16, whereas the test expected lexical exit 15.

The prior `be16c811d29c15dd7a2c9dc84609722046aa99ed` run set exposed a separate Milestone 9A failure: Stage3 JIT-cache miss writes a 6,144-byte cached PE with the same SHA-256 as Stage3 AOT, but the spawned child exits 1 without expected output. The positive test fixture should print `42`; the precise child runtime failure remains unresolved. Its 9B fixed-point gate also failed because the Stage8C2 manifest was not PASS, and the compiler skills result was 4/5 owing to the failed Stage0 self-host gate. Artifacts from that older checkpoint were partially downloaded and inspected; they do not qualify current source.

The four pre-documentation workflows on `468d0d3fc50bba57fb8e845b04f4d2f5c03d6d22` were pending without assigned jobs at last inspection (push Stage7A `53322486630`, push M6 `53322486720`, PR Stage7A `53322493261`, PR M6 `53322493258`). They are not final documentation-bearing HEAD evidence. The final docs commit must itself get four exact-head Windows Server 2022 runs; all four steps and artifacts must be reviewed.

Still blocking: annotated AST -> typed SSA; general record-driven HLSL/DXBC and SPIR-V 1.3; full CBuffer types/arrays/layout parity; actual VS+PS and CS WARP GPU execution; Stage3 JIT-cache child execution; exact-head 4/4 CI and independent artifact audit. Keep this issue open. **DEFER / NOT ACCEPTED.**
