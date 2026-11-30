# AI Session State - Sharnou Compiler

## AUTHORITATIVE ACTIVE STATUS — CA-2026-11-30 COMPILER INTEGRITY AUDIT — 2026-11-30

- Repository: `Sharnou/Sharnou-Compiler`.
- Active audit/repair branch: `devagent-ca4-section-header-fix-20261130`.
- Current branch tip: `88235326f15358891658b94fd60c49920a6e3d1c`. The tested code/workflow commit is `a669cfb823b96b5e85e1c13f4cdb98d1d5cc1151`; the later commits on the branch update audit/session documentation and PR records only.
- PR #94 (CA-4.4) remains OPEN / DRAFT / UNMERGED; PR #93 (CA-4.3), #92 (CA-4.2), and #91 (CA-4.1) remain separate OPEN / DRAFT / UNMERGED audit/repair records. The broader CA audit PRs #78–#94 remain unmerged. No default-branch update, baseline promotion or release has occurred.
- Latest exact-head full Windows run: [46429244052](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46429244052), SUCCESS on tested code head `a669cfb823b96b5e85e1c13f4cdb98d1d5cc1151`. It passed CA-2.2, CA-4.2, CA-4.4, H.4.0-B/C/D, E.1/E.2, E.3.1 capture, original M1-M6 replay, isolated Fix1 replay, and the final E.3.2 evidence gate. No job step failed.
- **Frozen E.3.2 reference:** artifact [15382838709](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46429244052/artifacts/15382838709), 120,737 bytes, SHA-256 `4dc1e88a9f7939e70c6f6412d650cee30e9c96a378104b74fc9116f8d52b3f69`; exactly 83 executed, 83 passed, 0 failed, 0 skipped. Its 44 generated-PE and 64 evidence inventory entries were independently verified against ZIP member sizes and hashes. The original archive, sidecar, archived verifier and five original test drivers remain unchanged.
- **Historical original M1-M6 replay:** artifact [15383013425](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46429244052/artifacts/15383013425), 79 executed, 36 passed, 43 failed, 0 skipped. This historical result remains preserved and is never replaced by Fix1 candidate evidence.
- **CA-1 — IAT/import integrity:** five pre-fix PE-verifier gaps reproduced; CA-1.1 verifier hardening and CA-1.2 Stage0 FirstThunk layout repair Windows-qualified together (119 assertions, five malformed variants rejected) on runs #46387172493 / #46387209850; PRs #79/#80 remain draft.
- **CA-2 — frontend/resource depth:** CA-2.1 reproduced four PowerShell CallDepthOverflow families at depth 768; 768-module acyclic control succeeded and two-node cycle rejected. CA-2.2 bounded recursion repair Windows-qualified 13/13 on run #46405082448; limits are expression/call 24, unary 64, block 64, semantic/AST 64; PR #89 draft.
- **CA-3 — unsigned 64-bit immediates:** CA-3.1 reproduced high-bit U64 immediate rejection. CA-3.2 shared signed/unsigned validation and exact U64 serialization passed Windows high-bit cases and 81 ABI planner cases on exact head `d403db2946a68829c4b52087834bac4c9396d300`, runs #46397998771 / #46398042379; frozen E.3.2 also reran 83/83. PRs #86/#87 draft.
- **CA-4.1 — entrypoint/unwind audit:** two malformed AddressOfEntryPoint mutations accepted pre-fix (skip PUSH RBP at 0x1001; enter unwind-unlisted probe helper at 0x13C2), run #46415337556, artifact #15376410975.
- **CA-4.2 — entrypoint/unwind repair:** verifier binds Stage0 image entrypoint to the first bounded RUNTIME_FUNCTION.BeginAddress. Both malformed variants reject; run #46426176499, artifact #15382625228; PR #92 draft.
- **CA-4.3 — section-header/permissions audit:** pre-fix Windows run #46428342466 accepted three malformed PE mutations: SizeOfHeaders 0x200 while section table ends 0x278; executable .idata; writable .reloc. Artifact #15383715990; PR #93 audit-only/draft.
- **CA-4.4 — section-header/permissions repair:** verifier now requires complete FileAlignment-rounded SizeOfHeaders, non-executable read/write .idata, and read-only initialized discardable .reloc. Exact workflow #46429244052 post-fix artifact #15384751649: clean baseline accepted, all three exact mutations rejected with intended diagnostics, zero accepted, three rejected, seven assertions. PR #94 draft.
- **CA-5.2 — output publication:** atomic last-known-good output transaction and path-alias protection Windows-qualified in run #46403116332; PR #88 draft.
- **CA-6 — cross-component/provenance consistency:** NOT YET EXECUTED; remains OPEN.
- **Next audit action:** CA-4.5 pre-fix relocation-block audit (block PageRVA alignment, SizeOfBlock minimum/evenness/range, block overlap/order and relocation target bounds), using fresh compiler-generated PEs and one-field mutations against the unchanged CA-4.4 verifier. Do not modify code until Windows observations identify any accepted malformed variants. Follow with data-directory/section range arithmetic, .pdata/.xdata completeness, unwind opcode/padding, chained-info and handler relationships.
- **Overall status:** CA-1 through CA-5 contain individually qualified isolated repairs, but the broad compiler audit is NOT COMPLETE; CA-6 is not yet executed and CA-4 still has planned mutation families. The E.3.2 83/83 candidate remains a frozen reference, not a replacement of the historical 79/36/43/0 result. E.4 NOT STARTED; H.4.0-F CLOSED. No merge, default-branch change, baseline promotion or release is authorized.

**Last updated:** 2026-11-30 Africa/Cairo
**Repository:** `Sharnou/Sharnou-Compiler`
**Branch:** `Sharnou-Compiler`
**Purpose:** Latest durable status for every future AI-assisted compiler/Engine generation, debugging, testing, and repair session.

> This file is the live status snapshot, not a claim that the AI can monitor the repository in the background. Update it at the end of every completed AI work session.

## Current status at a glance

- **Accepted project direction:** self-contained Sharnou compiler, PE32+ linker, runtime/standard library, Engine, IDE, and Honour War for Windows x64.
- **User-reported completed history:** Milestones 1-6 passed on the user's Windows PC.
- **Current development focus:** Default Milestone 7A remains Windows-CI verified (23/23). Draft PR #18 now contains an integrated baseline/ABI/typed-process-broker candidate at `3cefcd4dc9ecdd68dee137749a1dbd27f145e88c`; its exact-head Windows workflows pass, but the 32-path/149-commit candidate is unmerged and the broker is not security-accepted. Milestone 7B remains unaccepted.
- **Persistent AI status tracker:** [GitHub issue #8](https://github.com/Sharnou/Sharnou-Compiler/issues/8); update its body and this file after every completed AI generation/repair session.
- **Actionable blockers:** [Issue #1 - Windows x64 ABI and R25-R4 provenance](https://github.com/Sharnou/Sharnou-Compiler/issues/1); [Issue #9 - frozen 83-case baseline](https://github.com/Sharnou/Sharnou-Compiler/issues/9); [Issue #10 - user-local Milestone 7A acceptance](https://github.com/Sharnou/Sharnou-Compiler/issues/10); [Issue #14 - autonomous SharnouDevAgent](https://github.com/Sharnou/Sharnou-Compiler/issues/14).
- **Milestone 7A repository implementation:** present on the `Sharnou-Compiler` branch; implementation commit `943d24d857b89b9b30a426c8fb4025c05413d6a8`.
- **Plan-map documentation commits:** `c403b4b725200000ba89944798a4bcca618c9885` (AI preflight), `5a5b2c89d0c0c0a4d85bb4111ecb145a83be7cb9` (master plan), `aeb086429bc98e5094bf4d881c02b9100e4cb893` (issue register), and `e47dd7d5634ed5ccc9302d2d59241790f6de3bdc` (README links). The current state file was subsequently updated to include GitHub issue numbers.
- **Milestone 7A Windows CI:** latest default run [45638680338](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45638680338) passed 23/23 on `6899a086bb9b212a7a1e714d1e8fba375ae28fb6`; current default HEAD `f80dae6fc6efccce84bc733a7529664085b3250e` is three documentation commits ahead, with only the session-state file changed. User-local acceptance remains NOT REPORTED.
- **Frozen 83-case repository baseline:** PR #18 exact head `3cefcd4dc9ecdd68dee137749a1dbd27f145e88c` passes 83/83 in runs [45772673986](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45772673986) and [45772673929](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45772673929); the latter also passes the combined 7A/collection/ABI/broker gate. The baseline remains PR-only and is not on default.
- **Next action:** keep PR #18 draft for bounded human review; complete baseline provenance and remaining ABI/broker gates; keep 7B as a proposal until explicit acceptance.

## Verified project history (as reported by the user)

| Stage | User-reported result | Evidence classification |
|---|---|---|
| Milestone 1 | Hello.exe built and ran; output "Hello, Sharnou!", exit 0. SHA-256: `6CA5B29FDE63330258C5B4D349C63A27A2D4CB3FA57F07D4375BA6D4F2878F96`. | USER-REPORTED WINDOWS PASS |
| Milestone 2 | Hello and Arithmetic built and ran; 18 tests passed, 0 failed. | USER-REPORTED WINDOWS PASS |
| Milestone 3 | Native arithmetic and runtime variable mutation worked; 25 tests passed, 0 failed. | USER-REPORTED WINDOWS PASS |
| Milestone 4 | Six examples built, PE-verified, and ran; Stage 2 25/25, Stage 4 20/20, PE verifier 4/4. | USER-REPORTED WINDOWS PASS |
| Milestone 5 | Engine preflight 5/5; 12 example/Engine builds passed; Stage 5 25/25; combined PASS. | USER-REPORTED WINDOWS PASS |
| Milestone 6 | Engine preflight 5/5; 12 builds passed; Stage 6 9/9; combined PASS; user confirmed real 60-frame D3D11 window/device/swap-chain/render-target clear/present loop. | USER-REPORTED WINDOWS PASS |

The cumulative regression count is 83: Stage 2 (25) + Stage 4 (20) + PE verifier (4) + Stage 5 (25) + Stage 6 (9).

## Milestone 7A accepted scope

Implement actual native x64 control flow while preserving the existing Windows x64 function calling convention and stack-frame layout.

### Required language behavior

- `if` / `else`.
- `while`.
- Signed integer comparisons `<`, `>`, `<=`, `>=`, `==`, `!=`.
- Nested if/while structures.
- Runtime variable mutation and terminating loops.
- Correct behavior at signed integer comparison boundaries.
- Positive and negative tests for syntax, typing, diagnostics, and execution.
- Preserve prior functions, modules, arithmetic, PE imports, relocations, verifier, standard library, and D3D11 code.

### Condition semantics and documented restrictions

- Integer zero is false; any non-zero integer is true.
- Comparisons yield normalized 0 or 1.
- Nested blocks use lexical scope and each local retains its unique slot in the existing stack-frame allocator.
- Current documented restrictions: no chained comparisons, string comparisons, logical AND/OR, else-if shorthand, or return nested within a control-flow block. Unsupported constructs must be rejected with a line/column diagnostic.
- Preserve the Windows x64 ABI: argument registers, 32-byte shadow space, 16-byte call-site stack alignment, frame pointer, local slots, and function-call behavior.

### Expected native code generation

- Evaluate comparison operands, preserve one in a temporary slot, compare with `CMP`.
- Use signed `SETcc`: `SETL`, `SETG`, `SETLE`, `SETGE`, `SETE`, `SETNE`; normalize with `MOVZX EAX,AL`.
- Test conditions with `TEST EAX,EAX`.
- Generate near conditional branches (`JZ rel32`) and near unconditional branches (`JMP rel32`).
- For a while loop, branch to exit on false and jump back to the condition label after the body.
- Patch branch displacements in a dedicated fixup pass and reject out-of-range or unresolved fixups.

### Repository files observed

- `README.md` documents Stage 7A semantics and known restrictions.
- `Stage0/SharnouCompiler.ps1` contains the compiler source on the current branch.
- `Tests/Test-Stage7A.ps1` declares eight positive and twelve negative cases plus machine-code checks.
- `Examples/ControlFlow/` is the documented fixture root.
- Commit implementing Stage 7A: `943d24d857b89b9b30a426c8fb4025c05413d6a8`.

The existence of these files is repository evidence only. The user's Windows test result for 7A must be recorded separately when supplied.

## Current known blockers and risks

### B1 - Frozen 83-case suite absent from this branch

The current README explicitly states that the Milestone 6 branch imported for this work did not contain the 83-case source suites or fixture directories. The user's earlier local pass is retained as reported history. Before claiming preservation of 83 tests on this branch, recover/pin the exact test scripts and fixtures (including their SHA-256 values), add them without altering their semantics, run all 83 on Windows, and store the run report.

Tracking issue: [Issue #9 - Restore and pin the exact frozen 83-case Milestone 1-6 regression baseline](https://github.com/Sharnou/Sharnou-Compiler/issues/9). Related existing issue: [Issue #1 - R26.0 baseline / ABI audit](https://github.com/Sharnou/Sharnou-Compiler/issues/1). It describes a pinned R25-R4 baseline and ABI audit; do not assume its 83 cases are identical to the user's M1-M6 package without comparing archive contents and hashes. Keep that historical issue open until its scope is reconciled.

### B2 - Stage 7A Windows verification not recorded yet

Tracking issue: [Issue #10 - Milestone 7A Windows acceptance](https://github.com/Sharnou/Sharnou-Compiler/issues/10). Run `Tests/Test-Stage7A.ps1` through the repository `Test.ps1` on 64-bit Windows PowerShell 5.1 in an interactive desktop session. Capture all case outputs, exact pass/fail totals, exit code, compiler SHA-256, verifier SHA-256, branch and commit SHA. The current README expects eight positive programs, twelve negative programs, and instruction/branch encoding checks.

### B3 - ABI audit items in historical Issue #1

Issue #1 records risks that must be rechecked against the current compiler before self-hosting: missing PE unwind metadata for non-leaf functions, missing large-frame stack probing, incomplete nonvolatile-register/runtime ABI probes, and manually marshalled higher-arity Windows API calls rather than a generic signature-driven call builder. These are historical issue findings, not newly reproduced defects in this session. Do not silently mark them fixed.

### B4 - Self-hosting not yet demonstrated

No claim of a native self-hosted SharnouCompiler.exe is recorded here. Before M7 self-hosting, finish and verify control flow, restore the 83-case baseline, inventory the exact compiler source language requirements, then define the 7B+ plan.

## Constraints for all fixes

- Do not use MSVC, Clang, Visual Studio, MSBuild, external assembler, external linker, downloaded compiler, package installation, or another toolchain as a hidden fallback.
- Keep compiler output a genuine x64 PE32+ executable generated by Sharnou's own backend/linker.
- Keep PE imports, IAT, relocations, dynamic section layout, PE verifier, and Windows system DLL boundaries correct.
- Preserve current function calling convention and stack frame unless a separately reviewed ABI change is explicitly accepted.
- Fail closed on unsupported syntax, invalid types, unresolved labels/symbols, bad PE layout, missing APIs, arithmetic/branch errors, or unverified capabilities.
- Every new feature needs positive and negative tests.
- Keep source and scripts ASCII / UTF-8 without BOM.
- Do not claim test success without native Windows/CI evidence.

## Mandatory next-session checklist

1. Read `AI_START_HERE.md`.
2. Read `Docs/AI-SESSION-STATE.md` (this file), `Docs/AI-DEVELOPMENT-PLAN.md`, and `Docs/AI-ISSUE-REGISTER.md`.
3. Read current `README.md`, renderer roadmap if relevant, actual current compiler, PE verifier, `Test.ps1`, Stage 7A tests, and the frozen baseline if present.
4. Inspect current branch, latest commit, open issues, PRs, and CI/test evidence.
5. Resolve B1 and B2 before moving to the native self-hosting compiler.
6. Only then generate or repair source files.
7. At session end, update this state file, plan map if scope/status changed, issue register, and the dedicated GitHub AI status issue.

## Latest session entry - 2026-11-20

- User accepted the Milestone 7 readiness audit: control flow must precede self-hosting.
- User explicitly accepted Milestone 7A requirements: if/else, while, six signed comparisons, native x64 branches, preservation of the calling convention/frame, preservation of 83 regressions, positive/negative edge tests, ASCII/no BOM, and no external native toolchain.
- Repository review found Stage 7A implementation commit `943d24d` and a Stage 7A test runner; repo README simultaneously notes the 83 source suites/fixtures are not present on this branch.
- This session adds `AGENTS.md`, `AI_START_HERE.md`, `Docs/AI-DEVELOPMENT-PLAN.md`, `Docs/AI-SESSION-STATE.md`, `Docs/AI-ISSUE-REGISTER.md`, README links, and tracking issues #8, #9, and #10. It does not modify compiler source.
- Future sessions must read the source-of-truth files before any code generation or repair, then update `Docs/AI-SESSION-STATE.md` and issue #8 with the new result.
- Next: capture M7A Windows acceptance and reconcile/restore the exact 83-case baseline before starting 7B self-hosting source generation.


## Repository and automation status update - 2026-11-20 22:39 Africa/Cairo

This update records the live GitHub state reviewed for the user's request to keep an authoritative plan map, save each AI generation/repair status, track unresolved issues, and require a read-first review before future source work.

### Current branch and Milestone 7A evidence

- Default development branch: `Sharnou-Compiler`.
- Branch HEAD at review: `fc015ba925c001e1f647f3897736f6f4bd64f0dc`.
- Stage 7A implementation commit: `943d24d857b89b9b30a426c8fb4025c05413d6a8`.
- Windows Actions run `44813123428` completed with conclusion `success` on `windows-latest`, at HEAD `fc015ba925c001e1f647f3897736f6f4bd64f0dc`. The job passed source-encoding validation and ran the Stage 7A test entry point. This is **WINDOWS CI PASS**, not a user-local test report.
- Stage 7A declares 8 positive runtime cases, 12 negative diagnostic cases, and 3 instruction/branch encoding checks (23 total). The user has not supplied a separate local 7A run result in this session.

### Open pull requests and evidence boundaries

- **PR #6 - Restore frozen Milestone 6 83-case regression baseline.** Feature branch `automation/restore-m6-83-regression`; head `9dfe1bc09685a6f7deb9d29b5192b1aae0686039`; Windows run `44700641397` succeeded. PR evidence reports 83/83: Stage 2 (25), Stage 4 (20), PE verifier (4), Stage 5 (25), Stage 6 (9). It pins the Milestone 6 package SHA-256 `0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164`. The PR preserves the original archived tests/fixtures and uses an isolated compatibility adapter for the Stage 2 fixture whose old negative expectation became supported by Stage 7A. **PR is open and unmerged**; the 83-case suite is not yet part of this default branch.
- **PR #5 - Milestone 7B Boolean and control-flow semantics.** Feature branch `automation/milestone-7b-boolean-loop-return`; head `0b8dee87b699eabcaaac37f111686231fb29a82c`; Windows run `44693097619` succeeded. PR reports Stage 7A 23/23 and Stage 7B 32/32. It proposes Boolean values, short-circuit logical operators, break/continue, and nested returns. **It remains open and unmerged.** These additions are not recorded as user-accepted scope by this session; do not merge or silently treat them as approved.
- **PR #7 - Native SharnouDevAgent test/development utility.** Draft PR on `automation/sharnou-dev-agent-native`; head `ac3849800412b1208acb540ef090ffb3ac0455ca`; Windows run `44758761226` succeeded through native example build/run, control-flow regressions, DevAgent run, and artifact upload. The PR explicitly describes this as a native test orchestrator, **not an AI source-generating agent**. It remains open and draft.
- **PR #4 - Complete compiler/Engine roadmap and production automation gates.** Open, unmerged documentation/workflow proposal. Do not assume its scheduled GitHub workflow or PR contents are active on the default branch until merged.
- No pull request was merged or modified during this review.

### Open issues and carry-forward risks

- **Issue #8** remains the canonical AI development/status tracker.
- **Issue #9** remains open because PR #6 is not merged into the default branch, even though its feature branch has a successful Windows 83/83 run.
- **Issue #10** remains open for the Stage 7A acceptance record and the relationship to the restored frozen baseline. The default-branch Stage 7A Windows CI run is now green; retain this as CI evidence and do not mislabel it as the user's local report.
- **Issue #1** remains open for historical Windows x64 ABI and baseline findings: PE unwind metadata, large-frame stack probing, nonvolatile-register/stack/argument runtime probes, and generic checked marshalling for higher-arity Windows API calls. These are historical findings to re-audit, not newly reproduced failures in this review.
- Native self-hosting is not demonstrated. Do not generate the full compiler-in-Sharnou implementation until the accepted control-flow and frozen-baseline gates are reconciled and the source-language gap analysis is completed.

### Persistent read-first and save-after-work protocol

Before every future AI source generation, bug diagnosis, test repair, compiler/PE/ABI/Engine change, or issue triage, read the current branch versions of:
1. `AGENTS.md`
2. `AI_START_HERE.md`
3. `Docs/AI-SESSION-STATE.md`
4. `Docs/AI-DEVELOPMENT-PLAN.md`
5. `Docs/AI-ISSUE-REGISTER.md`
6. `README.md`
7. The exact compiler, verifier, fixtures, tests, renderer roadmap, and open issue/PR context relevant to the requested task.

At the end of each completed AI work session, persist the source paths changed, branch/commit/PR, compiler/verifier/source hashes, exact test totals and outputs, exit codes, evidence classification, blockers, and next action. Update this state file and Issue #8. Update the issue register and create/update actionable GitHub issues when new defects are found. Update the master plan only when accepted scope, dependency order, or milestone status changes. A no-code session must explicitly say that no compiler source was changed and no tests were run by the assistant.

### Automation status and limits

- Existing enabled task automation **Sharnou DevAgent Progress** runs daily.
- Existing enabled task automation **Advance Sharnou Stack** runs weekly.
- Three legacy Honour War daily-upgrade automations remain disabled; do not reactivate them.
- The repository's read-first rule applies to manually initiated AI work; the scheduled tasks are additionally instructed to read and persist the state on every scheduled run.
- There is no event hook that can observe every arbitrary ChatGPT message or guarantee a background save immediately after every user turn. Do not promise unattended, per-message monitoring. Scheduled runs and the mandatory per-session update protocol are the available persistence mechanisms.

### Work performed in this session

- Read the repository's mandatory agent instructions, AI preflight, plan, state, issue register, and README.
- Inspected branch HEAD, open issues, open PRs, Windows Actions runs/jobs, and existing task automations.
- No compiler, PE verifier, example, or test source was generated or modified.
- No native build or test was executed by the assistant. All run results above are GitHub Actions evidence from the linked runs.
- Updated only the project status/governance records and the prompts of the two existing enabled Sharnou compiler/stack automations; no PR was merged and no source implementation was changed.

### Next dependency-ordered actions

1. Review PR #6's archived package identity, adapter, manifest, and full Windows 83/83 logs; integrate it only through the repository's review/approval process.
2. Preserve the Windows CI success for Stage 7A and capture any user-local 7A validation separately.
3. Review the scope and compatibility of PR #5 before treating its Stage 7B features as accepted.
4. Re-audit Issue #1 ABI risks against the actual current compiler before larger compiler/runtime work.
5. After the baseline and control-flow gates are accepted, perform the construct-by-construct Milestone 7B/7C language-gap analysis, then stage the self-hosting implementation plan.


## Latest persisted session - 2026-11-20 22:49 Africa/Cairo

**Session type:** Repository state review and documentation/status persistence only.

**Repository:** Sharnou/Sharnou-Compiler  
**Branch:** Sharnou-Compiler  
**Starting HEAD reviewed:** f5a12b7c967370bb511a8d4ec6c8a6b9f9afc4b9

### User-confirmed and accepted

- Milestones 1-6 remain USER-REPORTED WINDOWS PASS. In particular, M6: Engine foundation preflight 5/5; all 12 example/Engine builds pass; Stage 6 D3D11 suite 9/9; actual window, DXGI/D3D11 device and swap-chain, render target, 60-frame clear/present, and fail-closed runtime handling passed locally.
- The user accepted that self-hosting must be preceded by native control flow.
- Milestone 7A is the next accepted implementation: native if/else, while, signed comparisons (<, >, <=, >=, ==, !=), nested control flow, loop termination, runtime mutation, signed integer edge coverage, source-located diagnostics, and fail-closed unsupported syntax.
- Keep the existing Windows x64 ABI and stack layout intact, including argument registers, 32-byte shadow store, stack alignment, frame pointer, local/temporary slots, and function calls. Keep PE/linker/import/relocation/verification behavior and all 83 M1-M6 regression cases.
- No external compiler/toolchain: no MSVC, Clang, Visual Studio, MSBuild, external assembler, external linker, downloaded compiler, or hidden fallback. Source/scripts/tests remain ASCII or UTF-8 without BOM.

### Live repository evidence and open work

- M7A source/tests are present on the default branch. Windows Actions run 44813123428 succeeded; classify this as WINDOWS CI PASS only. No new user-local M7A execution result was supplied in this session.
- Issue #9 remains open: exact frozen 83-case baseline restoration is represented by PR #6, head 9dfe1bc09685a6f7deb9d29b5192b1aae0686039, Windows CI run 44700641397 with 83/83, but PR #6 remains unmerged. The default branch still lacks the integrated frozen baseline according to current project docs.
- Issue #10 remains open until M7A acceptance evidence is captured and reconciled with the 83-case baseline.
- Issue #1 remains open for historical ABI re-audit: PE unwind metadata, large-frame stack probing, nonvolatile-register/runtime probes, and generic higher-arity Windows API call marshalling.
- PR #5's 7B Boolean/logical/break/continue/nested-return changes are proposed, open, and unmerged; they are not accepted scope without further user approval.
- PR #7 is a draft native test orchestrator, not an AI source-generating agent. PR #4 is an open/unmerged roadmap proposal.
- Native Sharnou compiler self-hosting is NOT DEMONSTRATED and must not be claimed.

### Persistence and read-first agreement

Before each future AI source-generation, bug-fix, compiler/linker/PE/ABI/Engine change, test repair, or issue-triage session, fetch and read current branch versions of AGENTS.md, AI_START_HERE.md, Docs/AI-SESSION-STATE.md, Docs/AI-DEVELOPMENT-PLAN.md, Docs/AI-ISSUE-REGISTER.md, README.md, and all task-specific code/tests/fixtures plus open issues/PRs and latest CI evidence.

At the end of each completed session, update this file and GitHub issue #8 with exact changed paths, branch/commit/PR, file hashes, test totals, exit codes/output, evidence category, issues/blockers, and next action. Update the plan map and issue register when accepted scope or blocker status changes. Preserve history; append status rather than silently replacing prior findings.

Daily Sharnou DevAgent Progress and weekly Advance Sharnou Stack task automations are enabled and already include read-first/persist-status prompts. They save on their configured schedule. They do not observe each arbitrary ChatGPT turn; manually started sessions must follow the repository instructions. The GitHub connector does not expose Projects V2 board writes, so the canonical plan map is Markdown plus linked Issues/PRs, not a visual Kanban update.

### Work performed and evidence classification

- Read the live repository instructions, plan, session state, issue register, README, and issues #8-#10.
- Reviewed default branch head and open PR states #4-#7.
- Inspected automation definitions and confirmed the two Sharnou compiler/stack automations are enabled; three legacy Honour War upgrade automations remain disabled.
- No compiler source, examples, tests, or build scripts changed. No build or test was executed by the assistant. This is a documentation/status update, not a source implementation or runtime validation.

### Next dependency-ordered action

Review PR #6 and exact baseline provenance/adaptation; capture user-local M7A verification separately from CI; re-audit issue #1 ABI findings; then complete compiler language-gap analysis before any full self-hosting compiler source generation.


## Scheduled compiler audit session - 2026-11-21 08:43 Africa/Cairo

### Repository and branch evidence

- Repository: `Sharnou/Sharnou-Compiler`.
- Default branch: `Sharnou-Compiler`.
- Starting default HEAD: `8f181ccf533947e41d1ebdfd39a58a02a46667d9`.
- The latest recorded default-branch Stage 7A Windows run is `44813123428`, conclusion `success`, at `fc015ba925c001e1f647f3897736f6f4bd64f0dc`. The six commits from that run to the starting HEAD changed only `Docs/AI-DEVELOPMENT-PLAN.md`, `Docs/AI-ISSUE-REGISTER.md`, and `Docs/AI-SESSION-STATE.md`. Current compiler/verifier/Stage7A-test/workflow blobs match the tested commit.
- Status-only documentation commits from this session: plan `75fd2281d203892c844cea2b70664239fd2af67a`; issue register `8fb0d5d57bcc6d50ac299c1a7175707e073e93d1`. No compiler, verifier, example, test, workflow, Engine, IDE, or game source was changed.

### Pull requests

- **PR #6** - `automation/restore-m6-83-regression`, head `9dfe1bc09685a6f7deb9d29b5192b1aae0686039`; open, unmerged, mergeable. Base `352c65e05524d494970b2d8b52b7089d12d19435`. Compare against current default reports 15 ahead / 15 behind from that common base; the PR diff is five added baseline/runner/workflow paths. Its compiler, PE verifier, Stage 7A test, and Stage 7A workflow blobs are identical to default.
- **PR #5** - `automation/milestone-7b-boolean-loop-return`, head `0b8dee87b699eabcaaac37f111686231fb29a82c`; open, unmerged, mergeable, not user-accepted. It is two commits ahead and 15 behind current default from the same common base. Changes only the compiler, `Test.ps1`, and a new Stage 7B test script.
- **PR #7** - `automation/sharnou-dev-agent-native`, head `ac3849800412b1208acb540ef090ffb3ac0455ca`; draft/open. It is a native test orchestrator proposal, not an AI source-generating agent.
- **PR #4** - `roadmap/compiler-stack`, head `c80828005c069956dca4ab3b045adc8afcce397b`; open/unmerged roadmap and automation proposal.
- Relevant PR #5/#6/#7 discussions and reviews returned no comments or review submissions. No PR was modified, merged, or created.

### Windows Actions evidence

- **Run 44813123428** - default-branch Stage 7A, `success`, at `fc015ba925c001e1f647f3897736f6f4bd64f0dc`; 23/23 (8 positive, 12 negative, 3 aggregate instruction checks). The current code/test/workflow blobs are unchanged from that commit.
- **Run 44700641397** - PR #6 frozen M1-M6 baseline, `success`, at PR head `9dfe1bc09685a6f7deb9d29b5192b1aae0686039`; Stage 2 25/25, Stage 4 20/20, PE verifier 4/4, Stage 5 25/25, Stage 6 9/9; total 83/83. Case-intent classification from the emitted case names: 36 positive, 47 negative. The manifest records suite totals, not polarity labels. The run log includes two encoding PASS lines in addition to the 83 case results; there were zero FAIL lines. The job conclusion is success; a separate process exit-code line was not emitted.
- **Run 44700641419** - PR #6 Stage 7A, `success`, on the same PR head; 23/23 (8 positive, 12 negative, 3 instruction checks), combined PASS. This is the same 7A compiler/verifier/test source as default.
- **Run 44693097619** - PR #5 Stage 7A + proposed Stage 7B, `success`; Stage 7A 23/23 and Stage 7B 32/32 (15 positive, 13 negative, 4 instruction checks). It did not run the 83-case baseline.
- **Run 44758761226** - PR #7 native DevAgent utility, `success`; built the native PE32+ executable, ran Stage 7A 23/23, then ran `SharnouDevAgent.exe` with explicit process exit code 0 and uploaded artifact ID `14654214120`.
- The run query for current default HEAD `8f181ccf533947e41d1ebdfd39a58a02a46667d9` returned no PR-triggered runs; the default-branch combined status response was empty. Do not infer a new run on that exact HEAD.

### Source hashes and static review

- Current default `Stage0/SharnouCompiler.ps1` SHA-256: `c97bd0c4d9ad94b1b4855bbdcd6f843f563f75b35771106ae8976cae2bbda250` (blob `ee01ef77b068df5d149934fbf463c43b34c54bf3`).
- Current default `Tools/SharnouPEVerify.ps1` SHA-256: `953a20c2274eee42eee2523c5608fd48e6dc574e4b5465464e910db560d55179` (blob `3606b57920043882a2277ad41fd0e0578156944a`).
- Current `Tests/Test-Stage7A.ps1` SHA-256: `ffd8a3518d8fc943adb97e319a29a8822d4e5c409226597d0010b40da23eae05` (blob `80d8df1c9a6da7c8fb6f2b414c2929f07ba44804`).
- These files contain only ASCII bytes and no UTF-8 BOM.
- Static 7A audit: comparison nodes save the left operand in a temp slot, use `CMP EAX,ECX`, signed `SETL/SETG/SETLE/SETGE/SETE/SETNE`, then `MOVZX EAX,AL`. Conditions use `TEST EAX,EAX`; `JZ rel32` and `JMP rel32` fixups compute target minus the next instruction RVA. Lexical scopes and the existing frame/prologue/epilogue path are retained. The three instruction checks are byte-pattern presence scans rather than a full rel32 target decoder.
- Current-source ABI re-audit confirms issue #1 risks: `Set-FrameSize` allows up to 0x100000 bytes; `Emit-Prologue` emits a direct `sub rsp,imm32` without `__chkstk` or page-touch probing; the PE header's stack commit is 0x1000; the linker emits four sections and leaves the exception directory zero, with no `.pdata` / `.xdata`. This is REPOSITORY PRESENT / STATIC REVIEWED, not a reproduced runtime failure. No unwind, large-frame, or nonvolatile-register sentinel runtime test was run.
- Higher-arity Windows API calls remain manually marshalled; no generic signature-driven call builder was found in this audit.

### Frozen baseline provenance and adaptation

- PR #6 manifest pins M6 archive SHA-256 `0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164`, compressed payload SHA-256 `3dd1d7417874159c0bc625edbbc1e8cee1ae7d8a6ea42f30b4dd80ba92102748`, and original `SHA256SUMS.txt` digest `61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9`; payload inventory is 88 members. The runner verifies the compressed payload and each member against its embedded hash. It records but does not independently re-read the original SHA256SUMS file.
- A temporary Stage 2 adapter removes the obsolete pre-7A negative `if` expectation and runs that unchanged archived fixture as a positive Stage 7A case. The hash-pinned archived script and fixture remain unchanged.
- The separate R25-R4 archive in issue #1 has SHA-256 `CA01AEACB2E35C6E8039E58F15202A01399DAEA3E0A24E7B4D357772C8EF1274`; its file-by-file comparison with this M6 package remains NOT RUN.

### 7B candidate review (proposal only)

- PR #5 compiler SHA-256: `3c2bfcd0e71e30da8f2be36fa49f6574bd609ebe1a7831a16aa45ae22ebd93b3`; Stage 7B test SHA-256: `5bc84bd4de3418dc37a0a89b6c518e12e7f0d0d7eb17355230ec9fcca563d796`; `Test.ps1` SHA-256: `e743b8615ce49fa52427ee7f9d37d575ade716cbcf6f0231e9bae8d403f09217`.
- Static review covers Boolean values, typed `!`, `&&` / `||` precedence, branch-based short-circuit lowering, nested loop-target stack, and direct epilogues for nested returns. The existing tests prove constant-left short-circuit side-effect suppression, inner-loop break/continue, and nested returns.
- Additional proposal tests: dynamic variable-left short-circuit side effects; outer-loop continue while an inner loop is active; deeper mixed `&&` / `||` branch-target validation; Boolean function argument/return rejection; return-path analysis edge cases; explicit `while(false)`; and standalone `.sharnou` examples. Existing 7B machine checks scan opcode presence and do not decode branch targets. No code was copied from PR #5.

### Native SharnouDevAgent state

- PR #7 CI built `Build/Stage7A/SharnouDevAgent.exe`, SHA-256 `9F128ED96972858B13C763B4324813B3D6A1970737F2403C10C70717CE947341`; the process ran with exit code 0 and artifact ID `14654214120`.
- The program checks workspace files, tests child-process exit propagation, and launches PowerShell to run Stage 7A. It explicitly reports `Self-hosted native SharnouCompiler.exe: NOT YET IMPLEMENTED`.
- Native test utility: WINDOWS CI PASS on open draft PR. Autonomous AI source-generating agent: NOT IMPLEMENTED / NOT RUN. No persistent worker/checkpoint/recovery, Windows-host deployment, or restart/runtime proof exists.

### Changes, blockers, and next task

- Changed paths this session: `Docs/AI-DEVELOPMENT-PLAN.md`, `Docs/AI-ISSUE-REGISTER.md`, and this session-state file only. No compiler, verifier, example, test, workflow, Engine, IDE, or game source changed. No PR changed. No workflow was manually dispatched. No native build or test was run by the assistant.
- Evidence classification: M1-M6 remains USER-REPORTED WINDOWS PASS; M6 83/83 and M7A 23/23 on PR #6 are WINDOWS CI PASS; PR #5 7B 32/32 is WINDOWS CI PASS on an unaccepted candidate branch; current ABI findings are REPOSITORY PRESENT / STATIC REVIEWED; autonomous native AI agent is NOT RUN / NOT IMPLEMENTED.
- Blockers: PR #6 is not integrated; R25-R4 baseline equivalence is not established; issue #1 unwind/stack-probe/runtime ABI gates remain open; PR #5 7B is unaccepted and not tested with the 83-case baseline; native AI agent is not implemented.
- Next bounded task: obtain the user's review decision for PR #6. After baseline integration and explicit implementation authorization, isolate 7B on top of that baseline, close the listed test gaps, and require same-commit Windows CI for 83 + 23 + 32 = 138 results. Keep ABI repair and self-hosting as separately gated work.


## Scheduled compiler audit - 2026-11-21 09:11 Africa/Cairo

### Repository and pull-request state

- Repository: `Sharnou/Sharnou-Compiler`; default branch: `Sharnou-Compiler`.
- Starting default HEAD for this audit: `b46e81b3e9643c1c4be8f8c615a79be329779346`.
- Open issues rechecked: #1, #8, #9, #10. All remain open.
- Open PRs rechecked: #2 (open, not mergeable, release publisher proposal); #4 (open roadmap proposal); #5 (open, unmerged 7B proposal); #6 (open, unmerged baseline restoration); #7 (draft/open native test orchestrator).
- PR #6 head remains `9dfe1bc09685a6f7deb9d29b5192b1aae0686039`. Comparison against default is diverged (default 18 commits ahead, 15 behind from merge base `352c65e05524d494970b2d8b52b7089d12d19435`). PR #6 adds five baseline/runner/workflow paths; its compiler, PE verifier, Stage 7A test and Stage 7A workflow blobs match default. Do not merge it automatically.
- PR #5 head remains `0b8dee87b699eabcaaac37f111686231fb29a82c`; it changes only the compiler, Test.ps1 and Stage 7B test. It is not user-accepted scope.

### Windows Actions evidence

- Default branch run [44878709265](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44878709265): **success** at starting HEAD `b46e81b3e9643c1c4be8f8c615a79be329779346`; Stage 7A 23/23 (8 positive, 12 negative, 3 instruction checks). Job conclusion is success; no separate process exit-code line was emitted.
- PR #6 run [44700641397](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44700641397): **success** at PR head; frozen M1-M6 suites Stage 2 25/25, Stage 4 20/20, PE verifier 4/4, Stage 5 25/25, Stage 6 9/9 = **83/83**. Case-intent classification is 36 positive / 47 negative as recorded in issue #9; the manifest itself stores suite totals, not polarity labels. No FAIL lines; no separate process exit-code line.
- PR #6 run [44700641419](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44700641419): **success** on the same PR head; Stage 7A 23/23 (8 positive, 12 negative, 3 instruction checks). Thus the 83-case baseline and 7A each passed on one feature-branch commit, in separate Windows workflows. They are not yet integrated into default.
- PR #5 run [44693097619](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44693097619): **success**; Stage 7A 23/23 and proposed Stage 7B 32/32 (15 positive, 13 negative, 4 instruction checks). It did not run the 83-case baseline.
- PR #7 run [44758761226](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44758761226): **success**; built the native test-orchestrator utility, ran the Stage 7A regression, then reported `SharnouDevAgent process exit code: 0` and uploaded artifact ID `14654214120`. The executable explicitly reports that self-hosted native SharnouCompiler.exe is not implemented.

### Source identity and audit

- Default compiler: `Stage0/SharnouCompiler.ps1`, SHA-256 `c97bd0c4d9ad94b1b4855bbdcd6f843f563f75b35771106ae8976cae2bbda250`, Git blob `ee01ef77b068df5d149934fbf463c43b34c54bf3`.
- Default PE verifier: `Tools/SharnouPEVerify.ps1`, SHA-256 `953a20c2274eee42eee2523c5608fd48e6dc574e4b5465464e910db560d55179`, Git blob `3606b57920043882a2277ad41fd0e0578156944a`.
- Stage 7A test: `Tests/Test-Stage7A.ps1`, SHA-256 `ffd8a3518d8fc943adb97e319a29a8822d4e5c409226597d0010b40da23eae05`, Git blob `80d8df1c9a6da7c8fb6f2b414c2929f07ba44804`.
- PR #5 candidate compiler SHA-256 `3c2bfcd0e71e30da8f2be36fa49f6574bd609ebe1a7831a16aa45ae22ebd93b3`; Stage 7B test SHA-256 `5bc84bd4de3418dc37a0a89b6c518e12e7f0d0d7eb17355230ec9fcca563d796`; candidate Test.ps1 SHA-256 `e743b8615ce49fa52427ee7f9d37d575ade716cbcf6f0231e9bae8d403f09217`.
- Static M7A review: signed comparisons use CMP/SETcc/MOVZX; conditions use TEST and JZ rel32; loops use rel32 back-jumps. Existing frame/prologue/epilogue and Windows x64 call path are unchanged. Existing machine checks verify byte-pattern presence, not a complete branch-target decode.
- PR #6 baseline runner verifies the compressed payload SHA-256 and each embedded member hash, and uses a temporary adapter to reclassify the archived pre-7A `if` fixture as a positive case. It records the original SHA256SUMS digest but does not independently read/verify that original manifest. The separate R25-R4 archive comparison in issue #1 remains NOT RUN.

### Milestone 7B proposal audit - no implementation

- PR #5 adds Boolean literals/variables, unary NOT, precedence-aware AND/OR, branch-based short-circuit lowering, break/continue with an innermost-loop target stack, and nested return lowering. Its Windows 32/32 result is candidate-branch evidence only.
- Static defect found in the unaccepted PR #5 candidate: `Stage0/SharnouCompiler.ps1` lines 322-326, `Get-ConstantValue` evaluates the right operand when the left side of a logical expression is not a compile-time constant. Consequently a dynamic-left expression such as `flag && (1 / 0 == 0)` is rejected during compilation even when runtime `flag` is false and short-circuit semantics require the right side to be skipped. The OR mirror has the same issue. This is a static source finding, not a reproduced Windows failure. The current tests exercise constant-left short-circuit cases only.
- Before accepting 7B, add dynamic-left AND/OR skip-and-evaluate tests, mixed nested logical expressions, nested inner/outer loop break/continue target tests, explicit Boolean function argument/return rejection tests (the current ABI remains integer-only), deeper return-path/fallthrough cases, and standalone .sharnou examples.
- Replace opcode-presence-only checks with a bounded rel32 branch decoder that verifies every conditional/unconditional branch target lies within .text and resolves to an emitted instruction label. Preserve the existing frame layout and x64 ABI.
- Proposed code correction: when the logical left operand is unknown, return an unknown constant result without evaluating the right subtree for compile-time arithmetic faults; parser type checks already validate both operands. Only evaluate the right subtree when a known left value requires it.
- PR #5 does not include the frozen 83-case baseline. A candidate acceptance workflow must run 83 + 23 + 32 = 138 results on the same commit after the baseline is integrated or included in the isolated feature branch. No implementation branch or patch was created in this run.

### Native compiler and DevAgent state

- Native self-hosted `SharnouCompiler.exe`: **NOT BUILT / NOT RUN**.
- PR #7 native `SharnouDevAgent.exe`: **WINDOWS CI PASS as a test orchestrator only**, process exit 0, artifact ID `14654214120`. It is not an AI source-generating agent. Persistent worker/checkpoint/recovery, Windows-host deployment, and restart/runtime proof are absent.
- Issue #1 ABI gates remain open: unwind metadata, large-frame stack probing, nonvolatile-register/runtime probes, and generic checked Windows API marshalling. These remain separate prerequisites before full self-hosting acceptance.

### Changes and next bounded task

- Changed paths in this status commit: `Docs/AI-SESSION-STATE.md` and `Docs/AI-ISSUE-REGISTER.md` only. No source changes. No compiler/verifier/examples/tests/workflows/Engine/IDE/game files changed. No PR was created, modified or merged; no workflow was manually dispatched; no local Windows build or test was run by the assistant.
- Evidence: **WINDOWS CI PASS** for default M7A 23/23, PR #6 baseline 83/83 and M7A 23/23 on the same PR head, PR #5 candidate 7B 32/32, and PR #7 native test utility. **REPOSITORY PRESENT / STATIC REVIEWED** for compiler/PE source and the 7B candidate defect. **USER-REPORTED WINDOWS PASS** remains the user's M1-M6 report. **NOT RUN / NOT IMPLEMENTED** for self-hosted SharnouCompiler.exe and an autonomous AI source-generating DevAgent.
- Next bounded task: keep PR #6 open for normal review; after the baseline integration decision and explicit implementation authorization, prepare an isolated 7B correction/test patch on top of the frozen baseline. Do not dispatch or merge automatically. Require all 138 same-commit Windows results before accepting 7B. Keep ABI repair and native AI-agent implementation as separately gated tasks.

The resulting status-only commit SHA is recorded in GitHub issue #8 after the ref update.


## Scheduled compiler and DevAgent audit - 2026-11-22 08:46 Africa/Cairo

Repository: `Sharnou/Sharnou-Compiler`
Default branch: `Sharnou-Compiler`
Default HEAD at audit start: `25bc8aac1370b1d6024ae538956c49a6bbba4f07`
Status-only issue-register commit: `329f1aac33e4a3ed4f5bbbc03ce3d3667d5776bf`

### Live PR state

- PR #6: OPEN / UNMERGED; head `9dfe1bc09685a6f7deb9d29b5192b1aae0686039`; GitHub reports mergeable=false; compare to default is 15 ahead / 19 behind with merge base `352c65e05524d494970b2d8b52b7089d12d19435`. Five baseline-related paths are added. Compiler, verifier, Stage 7A test, and root Test.ps1 blobs are identical to current default. Do not merge, rebase, or rewrite automatically.
- PR #5: OPEN / UNMERGED / NOT ACCEPTED; head `0b8dee87b699eabcaaac37f111686231fb29a82c`; mergeable=false; 2 ahead / 19 behind. Its 7B implementation is a proposal only.
- PR #7: OPEN / DRAFT; head `ac3849800412b1208acb540ef090ffb3ac0455ca`; mergeable=false. It is a native test orchestrator, not an AI source-generating agent.
- PR #4 and #2 remain open/unmerged; PR #3 is merged. Issues #1, #8, #9, #10 remain open.

### Windows Actions evidence

- Run 44880127825: default HEAD `25bc8aac1370b1d6024ae538956c49a6bbba4f07`; `windows-stage7a` success; encoding check PASS; Stage 7A 23 passed / 0 failed / 23 total; Combined result PASS.
- Run 44700641397: PR #6 head; `windows-m6-83` success; Stage 2 25/25, Stage 4 20/20, PE verifier 4/4, Stage 5 25/25, Stage 6 9/9; frozen baseline PASS 83/83.
- Run 44700641419: same PR #6 head; `windows-stage7a` success; Stage 7A 23/23; Combined result PASS.
- Run 44693097619: PR #5 head; `windows-stage7a` success; Stage 7A 23/23 and proposed Stage 7B 32/32 (15 positive, 13 negative, 4 instruction checks). It did not run the 83-case baseline.
- Run 44758761226: PR #7 head; `windows-stage7a` success; native DevAgent repeated Stage 7A 23/23, verified child exit code 7 propagation, exited 0, and uploaded artifact ID `14654214120`.
- The 83-case intent split is classified as 36 positive / 47 negative; the manifest records suite totals only. No workflow was dispatched in this run.

### Audit findings

- Current default compiler/verifier/Test-Stage7A blobs: `ee01ef77b068df5d149934fbf463c43b34c54bf3`, `3606b57920043882a2277ad41fd0e0578156944a`, `80d8df1c9a6da7c8fb6f2b414c2929f07ba44804`. Recorded SHA-256 values remain `c97bd0c4d9ad94b1b4855bbdcd6f843f563f75b35771106ae8976cae2bbda250`, `953a20c2274eee42eee2523c5608fd48e6dc574e4b5465464e910db560d55179`, and `ffd8a3518d8fc943adb97e319a29a8822d4e5c409226597d0010b40da23eae05`.
- PR #6's baseline runner pins the original M6 archive and compressed payload. It validates the payload and embedded member hashes but does not independently read the original `SHA256SUMS.txt`; the manifest provenance boolean is not independently reproduced by the runner. R25-R4 file-by-file comparison remains NOT RUN.
- Re-review correction: PR #5's `Get-ConstantValue` traverses the RHS when the left operand is dynamic. This is compile-time constant-arithmetic validation, not runtime RHS evaluation. Since the RHS may be reachable, constant divide-by-zero rejection can be a deliberate fail-closed policy. The previous session overclassified this as a confirmed short-circuit defect. The actual gap is missing dynamic-left side-effect tests for AND/OR skip and evaluate paths.
- PR #5 has 15 positive, 13 negative, and 4 opcode-presence checks. It lacks explicit negative tests for Boolean function arguments/returns and a rel32 target decoder. The current branch/loop emitter uses JZ/JNZ and JMP rel32 fixups; loop targets are pushed/popped with try/finally. ABI-critical functions `Emit-CallFunction`, `Set-FrameSize`, `Emit-Prologue`, and `Emit-Epilogue` are unchanged from default. Issue #1's unwind metadata, large-frame stack probing, nonvolatile-register probes, and generic API marshalling remain open.
- The PR #7 native agent is a test orchestrator only. It checks workspace files, tests child-process exit-code propagation, and runs PowerShell tests. It does not generate source or build a self-hosted compiler.

### Native build/runtime status

- Native self-hosted `SharnouCompiler.exe`: NOT BUILT / NOT RUN.
- Native `SharnouDevAgent.exe`: WINDOWS CI PASS as a test orchestrator on PR #7; artifact ID `14654214120`; process exit code 0. Not merged or deployed.
- Autonomous source generation, persistent worker/checkpoint/recovery, Windows-host deployment, and restart/runtime proof: NOT IMPLEMENTED / NOT RUN.

### Changes and next dependency

- Changed paths in this run: `Docs/AI-ISSUE-REGISTER.md` and this session-state file only. No source changes: compiler, verifier, examples, tests, build scripts, workflows, Engine, IDE, and game source are unchanged. No PR changes, merge, rebase, or workflow dispatch.
- Evidence: M1-M6 USER-REPORTED WINDOWS PASS; default 7A and PR #6 baseline/7A WINDOWS CI PASS; PR #5 7B WINDOWS CI PASS on an unaccepted, stale branch; PR #7 native test orchestrator WINDOWS CI PASS; 7B observations REPOSITORY PRESENT / STATIC REVIEWED; self-hosting and autonomous agent NOT RUN / NOT IMPLEMENTED.
- Next bounded task: resolve PR #6's stale/non-mergeable integration path by explicit review without altering the frozen payload. Once baseline is integrated or equivalently included in a fresh isolated candidate branch, prepare the corrected 7B patch plan and require all 138 cases (83 + 23 + 32) to pass on one Windows commit. Keep ABI repair and autonomous agent work separately gated.


## PR mergeability re-check correction - 2026-11-22

The initial PR metadata read in the preceding audit returned `mergeable=false` for PR #6, #5, and #7. Two subsequent live reads returned `mergeable=true` for PR #6, #5, #7, and #4 at then-current default HEAD `c7bd85a108d97800e7f03b338cf60089a18f4f4e`. The later repeated value supersedes the initial value. All remain OPEN / UNMERGED; PR #7 remains DRAFT. Do not describe them as merge-conflict blocked.

The compare endpoints still show divergence: PR #6 15 ahead / 21 behind; PR #5 2 ahead / 21 behind; PR #7 9 ahead / 21 behind; common merge base `352c65e05524d494970b2d8b52b7089d12d19435`. These are stale branches requiring review, not evidence of merge conflicts. PR #6 remains expressly unmerged by this automation. No PR state or source changed.


## Final PR metadata consistency note - 2026-11-22

Repeated live GitHub connector reads returned alternating `mergeable` values for PRs #6, #5, and #7 (false, true, false, then true). Treat the mergeable field as UNSTABLE / UNKNOWN for this session; do not infer conflicts or a clean merge from it. Stable facts: PR #6/#5 remain OPEN / UNMERGED and PR #7 remains OPEN / DRAFT / UNMERGED; head SHAs are unchanged; compare reports divergence. At default HEAD `c7bd85a108d97800e7f03b338cf60089a18f4f4e`, PR #6 was 15 ahead / 21 behind, PR #5 2 ahead / 21 behind, PR #7 9 ahead / 21 behind. Two later status-only documentation commits add two more commits to the default branch; re-run compare before any future branch operation. PR #6 must not be merged by this automation regardless of mergeability metadata. No PR state or source changed.


## Final default HEAD and PR divergence snapshot - 2026-11-22

At default HEAD `e965c0e0848855b48b1e7cfe27707e0d369eb56b`, compare reported PR #6 15 ahead / 25 behind, PR #5 2 ahead / 25 behind, and PR #7 9 ahead / 25 behind, all diverged from merge base `352c65e05524d494970b2d8b52b7089d12d19435`. The earlier two-commit increment referred to the state before the two final consistency-note commits; this snapshot supersedes it. The two status-only commits appended after this snapshot add two more commits to default, so expected behind counts become 27. Re-query before any future branch operation. GitHub mergeable metadata remains UNSTABLE / UNKNOWN after alternating reads. No PR is merged or modified.


## Session update - 2026-11-22 - baseline integration, 7A CI and ABI gate audit

**Session type:** Repository triage, frozen-baseline integration preparation, status synchronization and current-source ABI audit. No compiler or PE-verifier source was modified.

### Starting repository state

- Repository: `Sharnou/Sharnou-Compiler`.
- Default branch: `Sharnou-Compiler`.
- Starting/default HEAD: `d79873e1941b22f1f9eb1413d58e874d77d54e17`.
- Current compiler blob: `ee01ef77b068df5d149934fbf463c43b34c54bf3`; previously recorded content SHA-256 for that exact blob: `c97bd0c4d9ad94b1b4855bbdcd6f843f563f75b35771106ae8976cae2bbda250`.
- Current PE verifier blob: `3606b57920043882a2277ad41fd0e0578156944a`.
- Stage 7A test blob: `80d8df1c9a6da7c8fb6f2b414c2929f07ba44804`; root `Test.ps1` blob: `699eb04aefdf1149aa5807107ce351f8c2aae676`.

### B1 / Issue #9 - frozen M1-M6 83-case suite

The old PR #6 branch is open/unmerged and diverged 15 commits ahead / 27 behind the current default HEAD. It was not merged, rebased, or rewritten.

A fresh feature branch and PR were created to replay the exact same five baseline file blobs from the current default commit:

- Branch: `automation/m6-baseline-current-head-20261122`.
- Commit: `37451e384e2e7e669c8368882225619cc9a67e67`.
- New PR: [#11 - Restore frozen Milestone 6 83-case baseline on current default head](https://github.com/Sharnou/Sharnou-Compiler/pull/11).
- Base commit: `d79873e1941b22f1f9eb1413d58e874d77d54e17`.
- Changed paths (five additions only):
  - `.github/workflows/milestone6-baseline.yml`
  - `StdLib/Graphics.sharnou`
  - `Tests/BaselineM6/M6-83Cases.payload.json.gz.b64`
  - `Tests/BaselineM6/Test-Milestone6Baseline.ps1`
  - `Tests/BaselineM6/manifest.json`
- The exact blob identities from PR #6 were reused. No compiler, PE verifier, Stage 7A test, or existing test source was modified.
- Frozen M6 package SHA-256: `0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164`.
- Compressed payload SHA-256: `3dd1d7417874159c0bc625edbbc1e8cee1ae7d8a6ea42f30b4dd80ba92102748`; 88 embedded source/fixture members.
- New Windows workflow run [45003405485](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45003405485) started on PR #11 head `37451e384e2e7e669c8368882225619cc9a67e67`. At the time of this status write, job `windows-m6-83` was IN_PROGRESS; no result is claimed yet.
- Earlier PR #6 Windows run [44700641397](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44700641397) logged 83/83 on the old PR head. That historical result is not substituted for PR #11's own run.
- The separate R25-R4 archive file-by-file comparison remains NOT RUN. Its pinned SHA-256 is `CA01AEACB2E35C6E8039E58F15202A01399DAEA3E0A24E7B4D357772C8EF1274`. The two 83-case suites are not assumed identical.
- Issue #9 remains OPEN/BLOCKED pending PR #11 Windows 83/83, default-branch integration through normal review, and the separate R25-R4 comparison. No PR was merged.

### B2 / Issue #10 - Milestone 7A

Default-branch Windows run [44996610001](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44996610001) completed successfully on exact default HEAD `d79873e1941b22f1f9eb1413d58e874d77d54e17`.

- Job: `windows-stage7a`, conclusion `success`.
- Source encoding: ASCII/no-BOM check PASS.
- Test log: 8 positive runtime + 12 negative diagnostic + 3 instruction/branch encoding checks = 23 passed, 0 failed, 23 total.
- Test log includes `Stage 7A test result: PASS` and `Combined result: PASS`.

Classification: **WINDOWS CI PASS**. User-local Milestone 7A acceptance is still NOT REPORTED separately. Issue #10 remains open because the 83-case dependency and evidence reconciliation are still pending.

### H1 / Issue #1 - current Windows x64 ABI re-audit

Re-read current compiler and verifier. Static findings remain:

1. `Set-FrameSize` allows frame sizes up to `0x100000`. `Emit-Prologue` emits `push rbp; mov rbp,rsp; sub rsp,imm32` with no `__chkstk` or per-page stack-touch probe. PE stack commit is `0x1000`.
2. The linker emits only `.text`, `.rdata`, `.idata`, and `.reloc`; exception data directory is not populated. No `.pdata` / `.xdata` unwind records are emitted.
3. The verifier does not validate unwind metadata because the image does not yet contain it.
4. Higher-arity Windows API calls are manually emitted, not produced by a generic signature-driven checked marshaller.
5. No new runtime sentinel tests for nonvolatile registers, RSP alignment, stack arguments or unwind walking were executed in this session.

Classification: **REPOSITORY PRESENT / STATIC REVIEWED**. No ABI runtime test, stack-probe experiment or unwind-walking test was run. Issue #1 remains OPEN. Required gates: documented large-frame probing, Windows x64 unwind metadata and verifier support, nonvolatile-register/RSP/argument-value runtime probes, and validated generic Windows API argument marshalling.

### Issue #8 and scheduled status synchronization

The daily `Sharnou DevAgent Progress` automation was found disabled, despite its saved instructions already containing the mandatory read-first and persist-status protocol. It has been re-enabled. The weekly `Advance Sharnou Stack` automation remains enabled. The three legacy Honour War daily-upgrade automations remain disabled.

This does not provide per-chat-turn background monitoring. The repository read-first and save-after-session requirements remain active, and the scheduled automation runs only on its configured schedule.

### Evidence classification and next actions

- M1-M6: USER-REPORTED WINDOWS PASS.
- M6 frozen 83/83: WINDOWS CI PASS on old PR #6 head; fresh PR #11 run 45003405485 IN PROGRESS at status write.
- M7A: WINDOWS CI PASS 23/23 on current default HEAD, run 44996610001.
- ABI: REPOSITORY PRESENT / STATIC REVIEWED; acceptance BLOCKED.
- Native self-hosted `SharnouCompiler.exe`: NOT BUILT / NOT RUN.
- Autonomous source-generating DevAgent: NOT IMPLEMENTED / NOT RUN. The separate PR #7 artifact remains a test orchestrator, not an AI source generator.

Next dependency order:
1. Complete and inspect PR #11 Windows run 45003405485; require all five historical suite totals and 83/83 with zero failures/skips.
2. Review/integrate PR #11 through the normal PR review process; do not auto-merge.
3. Complete the exact R25-R4 archive comparison.
4. Close M7A local-acceptance evidence only when the user reports it; retain the current Windows CI result.
5. Implement and runtime-validate the ABI gates in issue #1 before starting native self-hosting.
6. Do not adopt the unaccepted 7B proposal in PR #5 without explicit user acceptance and same-commit baseline coverage.

No local Windows command was run by the assistant. No compiler, verifier, Engine or game source was changed. No default-branch source was modified. No PR was merged.


## Follow-up result - PR #11 frozen 83-case baseline - 2026-11-22

Windows Actions run [45003405485](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45003405485) completed successfully on PR #11 head `37451e384e2e7e669c8368882225619cc9a67e67`. Job `windows-m6-83` ID `137149638940` concluded `success`.

Exact log summaries:
- ASCII source / UTF-8 without BOM: PASS.
- Stage 2: 25 passed, 0 failed, 25 total.
- Stage 4: 20 passed, 0 failed, 20 total.
- PE verifier: 4 passed, 0 failed, 4 total.
- Stage 5: 25 passed, 0 failed, 25 total.
- Stage 6: 9 passed, 0 failed, 9 total.
- Aggregate frozen Milestone 1-6 baseline: **83/83 PASS**. No `FAIL:` lines were found in the job log.

Classification: **WINDOWS CI PASS on PR #11**. This is not default-branch integration and not user-local evidence. PR #11 remains open for review. After the two documentation-only default-branch status commits, its base branch is two commits ahead; those commits did not alter compiler or test sources. The PR has not been merged.

Issue #9 remains open until ordinary PR review/integration and the separate R25-R4 archive file-by-file comparison are complete. The R25-R4 comparison remains NOT RUN.


## PR #11 replay complete and branch synchronized - 2026-11-22

- PR #11: https://github.com/Sharnou/Sharnou-Compiler/pull/11
- Feature branch: `automation/m6-baseline-current-head-20261122`
- Current branch head after a non-force two-parent sync with latest default docs: `614a9badfd4aa2b9682bad384147c3b1e6066020`.
- Current default branch parent: `cbc8ea0e0bb65e1a4bf1de748fb9aad8d30433ae`.
- PR compare: 2 commits ahead, 0 behind; only the five intended frozen-baseline files appear in the PR diff.

Windows CI on the source/test tree before the documentation-only sync:
- [45003405485](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45003405485): `windows-m6-83` success, Stage 2 25/25, Stage 4 20/20, PE verifier 4/4, Stage 5 25/25, Stage 6 9/9; aggregate 83/83.
- [45003405576](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45003405576): `windows-stage7a` success, 23/23 on the same predecessor `37451e384e2e7e669c8368882225619cc9a67e67`.
- The sync commit adds only the two status-document commits as the second parent. Compiler, verifier, tests, fixtures, manifest and frozen payload blobs were not changed. No separate CI run is claimed on merge commit `614a9...`.

The default branch still does not contain the baseline; PR #11 remains OPEN / UNMERGED for normal review. The R25-R4 archive comparison remains NOT RUN.


## Final PR #11 state - 2026-11-22

- PR #11 head after synchronization: `939a8b63085e0ef8f2f23b01d5122d4c702e7625`.
- It was based on default HEAD `b90710f05abb85563e6c87885dbd72caba61899d`, compare 3 ahead / 0 behind at the time of that check.
- PR diff remains exactly five baseline files. No compiler, PE verifier, Stage 7A implementation, existing regression script or fixture is changed.
- Windows run 45003405485 passed the frozen M1-M6 suite 83/83, and run 45003405576 passed Stage 7A 23/23, both on predecessor source/test tree commit `37451e384e2e7e669c8368882225619cc9a67e67`. The later PR merge commits only synchronize status-document commits; compiler/verifier/tests/payload blobs are unchanged. No new runtime run is claimed for merge commit `939a8b6...`.
- The final status-doc write itself advances default branch after base `b90710f...`; PR #11 may therefore be one docs-only commit behind after this status write. This does not change its five-file diff or tested code/test blobs.
- PR remains OPEN / UNMERGED for review. The default branch still does not contain the frozen baseline. The R25-R4 archive comparison remains NOT RUN.


## Final current-head Windows validation - 2026-11-22

### PR #11 frozen baseline

- Branch `automation/m6-baseline-current-head-20261122`, exact tested head `3e8dec1475d45ae2537fc30bd398ebe5a7ee7b67`.
- Windows run [45004007198](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45004007198) completed SUCCESS; job `windows-m6-83` ID `137151468446`.
- Results: Stage 2 25/25; Stage 4 20/20; PE verifier 4/4; Stage 5 25/25; Stage 6 9/9; aggregate **83/83 PASS**; ASCII/no-BOM check PASS.
- Windows run [45004007206](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45004007206) completed SUCCESS on the same exact head; job `windows-stage7a` ID `137151468216`; Stage 7A **23/23 PASS**.
- No `FAIL:` result lines appear in either workflow log. These are WINDOWS CI PASS results on PR #11, not user-local runs.

### PR / issue state

- PR #11 is open and not merged. It adds exactly five frozen-baseline files. At this validation snapshot, PR branch compared 4 commits ahead / 0 behind default. Default HEAD at this status write: `bd72a8636e6948bbf4834dff4eae47c0fcf97c01`.
- Issue #9 remains OPEN until normal PR integration and the separate R25-R4 archive file-by-file comparison. The suite is not yet on default.
- Issue #10: default-branch Stage 7A run 44996610001 passed 23/23 on earlier default source HEAD; the PR #11 head also passed 23/23 in run 45004007206. User-local 7A result remains unreported.
- Issue #1 ABI status is unchanged: source-level static findings only; stack probing, unwind metadata, runtime preservation/stack/argument tests, and generic API marshalling remain unimplemented/unverified.
- Issue #8 body and this session-state file have been synchronized. Daily `Sharnou DevAgent Progress` is enabled; weekly `Advance Sharnou Stack` remains enabled. Legacy Honour War daily-upgrade tasks remain disabled.

The default-branch documentation commit below is status-only. No compiler, PE verifier, test, build, Engine, or game source was changed. No PR was merged.


## Latest PR #11 exact-head results - 2026-11-22

PR #11 current tested feature-branch head: `d33778f6f23a006965f25aeb4dfc8e55cdc49d22`.

Same-head Windows CI:
- M1-M6 frozen baseline [run 45004124843](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45004124843), job `windows-m6-83` ID `137151818001`, conclusion success: Stage 2 25/25, Stage 4 20/20, PE verifier 4/4, Stage 5 25/25, Stage 6 9/9; aggregate **83 passed, 0 failed, 83 total**.
- Stage 7A [run 45004124879](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45004124879), job `windows-stage7a` ID `137151817931`, conclusion success: **23 passed, 0 failed, 23 total** (8 positive runtime, 12 negative diagnostic, 3 instruction/branch checks).
- Both workflows report ASCII/no-BOM PASS and no failed test records.
- PR compare before this status-only commit: 5 commits ahead / 0 behind; exactly five frozen-baseline paths in the diff. Default base HEAD at this check: `e0e281ea53c5ace7279d42f949a5ee06cf0d80ee`.

The status-only documentation commit below advances default by one commit; PR #11 will therefore be one docs-only commit behind afterwards. Its compiler, verifier, five baseline files, fixtures and test source are unchanged. No CI result is claimed for any later merge-only PR commit.

Issue #9 remains open: PR review/integration is pending and the separate R25-R4 archive file comparison is NOT RUN. Issue #10 remains open: Windows CI passes but user-local 7A acceptance is not separately recorded. Issue #1 remains open and blocked on ABI implementation/runtime evidence.


## Final baseline and control-flow CI on synchronized PR head - 2026-11-22

PR #11 synchronized head `c525a4491f033dc882488ab84fbb312c5e477061` completed both Windows workflows successfully:
- [45004279512](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45004279512), job `windows-m6-83` ID `137152283687`: Stage 2 25/25, Stage 4 20/20, PE verifier 4/4, Stage 5 25/25, Stage 6 9/9; aggregate **83 passed, 0 failed, 83 total**.
- [45004279593](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45004279593), job `windows-stage7a` ID `137152283815`: **23 passed, 0 failed, 23 total** (8 positive runtime, 12 negative parser/type, 3 instruction/branch checks).
- Both jobs concluded success, both logs report ASCII/no-BOM PASS, and no FAIL test lines were present.

At this point the feature branch was based on default HEAD `81329d675b8383a54709f41c5a3203b422421740`, compare 6 ahead / 0 behind, and the PR diff contained only the five frozen-baseline paths. This status-only documentation commit may move the feature branch one docs-only commit behind; compiler, verifier, tests, fixtures and baseline payload are unchanged.

PR #11 remains OPEN / UNMERGED. The frozen 83-case suite is proven by Windows CI on the PR branch but is not yet in default. The R25-R4 archive comparison remains NOT RUN. M7A is WINDOWS CI PASS; user-local acceptance is still not separately recorded. ABI issue #1 remains OPEN and blocked on implementation/runtime evidence.


## Live compiler audit and Milestone 7B proposal - 2026-11-22

### Repository and branch
- Repository: `Sharnou/Sharnou-Compiler`.
- Default branch: `Sharnou-Compiler`.
- Default HEAD reviewed: `45c83e1941fd74ca1ce94a4f0bc9ffe72a43efe3`.
- Changed compiler/test/workflow paths: **none**. This run performed repository review, Windows CI log inspection, and status-only persistence.
- No feature branch, PR, source file, workflow, or user machine was modified. No workflow was dispatched.

### Milestone 7A and frozen baseline - same-head Windows evidence
- Default-branch Windows run [45004368571](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45004368571), job `windows-stage7a` (`137152555458`), completed SUCCESS on exact default HEAD `45c83e1941fd74ca1ce94a4f0bc9ffe72a43efe3`. Log: ASCII/no-BOM PASS; 8 positive runtime cases, 12 negative diagnostic cases, 3 instruction/branch checks; **23 passed, 0 failed, 23 total**; Stage 7A PASS; Combined PASS.
- PR [#11](https://github.com/Sharnou/Sharnou-Compiler/pull/11), branch `automation/m6-baseline-current-head-20261122`, exact head `135b7eec7bf13fc147756dfaeeb3f92eab57a250`, base SHA `45c83e1941fd74ca1ce94a4f0bc9ffe72a43efe3`, is OPEN / UNMERGED. Compare: 7 ahead / 0 behind; its diff is five baseline-related additions only.
- PR #11 Windows baseline run [45004395351](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45004395351), job `windows-m6-83` (`137152637466`), completed SUCCESS on exact PR head `135b7eec7bf13fc147756dfaeeb3f92eab57a250`. Logs: Stage 2 25/25; Stage 4 20/20; PE verifier 4/4; Stage 5 25/25; Stage 6 9/9; aggregate **83 passed, 0 failed, 83 total**; ASCII/no-BOM PASS.
- PR #11 Windows Stage 7A run [45004395353](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45004395353), job `windows-stage7a` (`137152637335`), completed SUCCESS on the same exact PR head `135b7eec7bf13fc147756dfaeeb3f92eab57a250`: **23 passed, 0 failed, 23 total** (8 positive, 12 negative, 3 instruction/branch checks).
- Thus 7A and all 83 M1-M6 cases have WINDOWS CI PASS on one current PR head, but the baseline remains absent from default until PR #11 is normally reviewed/integrated. This does not replace user-local 7A evidence.

### PR and issue state
- PR #11: OPEN / UNMERGED; current head `135b7eec7bf13fc147756dfaeeb3f92eab57a250`; compare 7 ahead / 0 behind; five additions only.
- PR #6: OPEN / UNMERGED, old head `9dfe1bc09685a6f7deb9d29b5192b1aae0686039`; compare to current default 15 ahead / 37 behind. Do not merge, rebase, or rewrite it automatically.
- PR #5: OPEN / UNMERGED, proposed 7B head `0b8dee87b699eabcaaac37f111686231fb29a82c`; compare 2 ahead / 37 behind, merge base `352c65e05524d494970b2d8b52b7089d12d19435`. It is stale relative to current default and is a proposal, not accepted implementation.
- PR #7: OPEN / DRAFT, head `ac3849800412b1208acb540ef090ffb3ac0455ca`; native DevAgent test orchestrator proposal only.
- PR #4: OPEN / UNMERGED. No PR was modified, approved, or merged.
- Issues #8, #9, #10 and #1 remain OPEN. Issue #9 awaits normal PR #11 review/integration and the separate R25-R4 archive equivalence comparison. Issue #10 still lacks a separate user-local M7A acceptance report. Issue #1 ABI gates remain unresolved.

### Milestone 7A source audit
- Current compiler blob: `ee01ef77b068df5d149934fbf463c43b34c54bf3`; recorded file SHA-256: `c97bd0c4d9ad94b1b4855bbdcd6f843f563f75b35771106ae8976cae2bbda250`.
- PE verifier blob: `3606b57920043882a2277ad41fd0e0578156944a`; recorded file SHA-256: `953a20c2274eee42eee2523c5608fd48e6dc574e4b5465464e910db560d55179`.
- Stage 7A test blob: `80d8df1c9a6da7c8fb6f2b414c2929f07ba44804`; recorded file SHA-256: `ffd8a3518d8fc943adb97e319a29a8822d4e5c409226597d0010b40da23eae05`.
- Static review confirms the current subset: signed integer comparisons, zero/nonzero integer truth conditions, comparison normalization, nested if/while, and label-based near-branch fixups. It explicitly rejects chained comparisons, string comparisons, logical AND/OR, else-if shorthand, and returns nested inside control-flow blocks. The Windows CI suite covers eight positive programs, twelve negative cases, and three instruction checks.
- ABI carry-forward remains: no large-frame stack probe, no `.pdata`/`.xdata` unwind metadata or exception directory, no executed nonvolatile-register/RSP/stack-argument sentinel suite, and no generic signature-driven Windows API marshaller. These are repository/static findings, not new runtime failures. Do not claim self-hosting readiness.

### Milestone 7B proposal - no implementation performed
The current PR #5 candidate reports Windows CI run [44693097619](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44693097619): Stage 7A 23/23 plus candidate Stage 7B 32/32 (15 positive, 13 negative, 4 instruction-presence checks), but it did not include the 83-case frozen baseline and is based on an old branch. Do not port or accept it wholesale.

A bounded proposal for a fresh 7B patch after the baseline is on the accepted base:
1. Boolean scalar values: `true`/`false`, normalized 0/1 storage, Boolean declarations/assignments; reject integer/Boolean implicit conversions and Boolean arithmetic.
2. Precedence and semantics: unary `!`, comparisons, then `&&`, then `||`; strict Boolean operands for logical operators; `==`/`!=` for matching types; ordered comparisons remain integer-only. Preserve existing integer conditions for 7A compatibility while allowing Boolean conditions explicitly.
3. Short-circuit native branches: `&&` skips RHS when left is false; `||` skips RHS when left is true; use existing rel32 fixup machinery. Add dynamic-variable-left side-effect tests for both skip and evaluate paths (the current candidate tests use constant left operands only).
4. Loop control: `break` and `continue` only inside loops; use a nested loop-target stack with push/pop in `try/finally`; break targets the current loop exit and continue targets its condition/header. Add deeper nested-loop and nested-if cases.
5. Nested returns: allow return in nested if/else/loop blocks, emit the existing ABI epilogue for each return edge; keep conservative definite-return analysis (a loop is not assumed to terminate). Functions remain up to four integer parameters and integer return values in this bounded stage; explicitly reject Boolean function arguments/returns until a separate ABI design is accepted.
6. Tests: preserve M6 83 + 7A 23; add runtime positives for Boolean assignment/equality/precedence, dynamic short-circuit skip/evaluate paths, break/continue including nested loops, nested returns; negative tests for mixed types, Boolean arithmetic/ordered comparisons, invalid loop-control placement, Boolean function ABI misuse, and missing return paths; add a rel32 decoder that validates each emitted branch target is within a valid code range rather than only checking opcode presence.
7. Keep the existing Windows x64 call convention and frame contract unchanged: RCX/RDX/R8/R9 integer arguments, EAX integer return, 32-byte shadow space, 16-byte call-site alignment, RBP frame, and existing local/temp stack-slot layout.

Dependency order: obtain normal review/integration of PR #11 (no auto-merge); complete the separate R25-R4 archive comparison; retain Issue #1 ABI gate. Only then create a fresh, isolated 7B feature branch from the accepted current baseline and run **83 + 23 + all 7B tests on the same exact commit**. No source patch, PR update, or workflow dispatch was performed in this run.

### Native compiler / DevAgent state
- Native self-hosted `SharnouCompiler.exe`: NOT BUILT / NOT RUN.
- PR #7 DevAgent: prior Windows CI run `44758761226` and artifact `14654214120` prove only a native test orchestrator. It is not a source-generating AI agent. Persistent autonomous worker/checkpoint/recovery, Windows-host deployment, and restart/runtime proof: NOT IMPLEMENTED / NOT RUN.
- M1-M6 user-local passes remain USER-REPORTED WINDOWS PASS. The current default M7A and same-head PR #11 baseline/7A results above are WINDOWS CI PASS. Source audit is REPOSITORY PRESENT / STATIC REVIEWED. No local Windows execution was performed by the assistant.


## Scheduled audit - 2026-11-23

### Repository and live branch state
- Repository: `Sharnou/Sharnou-Compiler`; default branch: `Sharnou-Compiler`; starting/default HEAD: `12a7daade17ee01519566eea5bc668ecab4a537e`.
- PR #6: OPEN / UNMERGED, branch `automation/restore-m6-83-regression`, head `9dfe1bc09685a6f7deb9d29b5192b1aae0686039`, 15 ahead / 39 behind current default. Its diff is exactly five baseline paths. It remains explicitly not mergeable by this automation.
- PR #11: OPEN / UNMERGED, branch `automation/m6-baseline-current-head-20261122`, head `135b7eec7bf13fc147756dfaeeb3f92eab57a250`, 7 ahead / 2 behind current default. The two commits behind are documentation-only changes to `Docs/AI-ISSUE-REGISTER.md` and `Docs/AI-SESSION-STATE.md`; compiler, verifier, Stage 7A test and workflow blobs match current default. Its diff remains the same five baseline paths.
- PR #5: OPEN / UNMERGED, unaccepted 7B proposal, head `0b8dee87b699eabcaaac37f111686231fb29a82c`.
- PR #7: OPEN / DRAFT, native DevAgent test-orchestrator proposal, head `ac3849800412b1208acb540ef090ffb3ac0455ca`.
- PR #4: OPEN / UNMERGED roadmap/automation proposal, head `c80828005c069956dca4ab3b045adc8afcce397b`.
- Issues #1, #8, #9 and #10 remain OPEN.

### Windows CI evidence
- Default branch run [45006046266](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45006046266), head `12a7daade17ee01519566eea5bc668ecab4a537e`, job `windows-stage7a`: SUCCESS. Stage 7A: 23 passed, 0 failed, 0 skipped; 8 positive runtime cases, 12 negative parser/type cases, 3 instruction/branch checks. ASCII/no-BOM check passed.
- PR #6 exact head: run [44700641397](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44700641397), job `windows-m6-83`, attempt 2: SUCCESS, 83/83; run [44700641419](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44700641419), job `windows-stage7a`, attempt 2: SUCCESS, 23/23.
- PR #11 exact head: run [45004395351](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45004395351), job `windows-m6-83`: SUCCESS, 83/83; run [45004395353](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45004395353), job `windows-stage7a`: SUCCESS, 23/23. Both ran against the same exact PR head.
- The 83-case suite breakdown is Stage 2 25/25, Stage 4 20/20, PE verifier 4/4, Stage 5 25/25 and Stage 6 9/9. Case-intent classification is 36 positive / 47 negative; the manifest and workflow aggregate report suite totals rather than separate polarity totals. The Stage 2 adapter moves the obsolete pre-7A `if` rejection fixture into the positive set in a temporary copy; the frozen payload and original script remain unchanged.
- PR #5 run [44693097619](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44693097619), exact head `0b8dee87b699eabcaaac37f111686231fb29a82c`: SUCCESS, Stage 7A 23/23 and proposed Stage 7B 32/32 (15 positive, 13 negative, 4 instruction checks). It did not run the 83-case baseline.
- PR #7 run [44758761226](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44758761226), exact head `ac3849800412b1208acb540ef090ffb3ac0455ca`: SUCCESS. Native `SharnouDevAgent.exe` was built with SHA-256 `9F128ED96972858B13C763B4324813B3D6A1970737F2403C10C70717CE947341`, executed with process exit code 0, and propagated a child exit code of 7. Artifact ID `14654214120`, ZIP digest `sha256:94a10a4ac3cb48f09c70497f2f9b6f63c46d8eaf183ed987e5a97d39d6aec8d1`, size 2556 bytes; expires 2026-12-04.

### Source and static audit
- Current default compiler blob: `ee01ef77b068df5d149934fbf463c43b34c54bf3`; Windows baseline runner reported compiler SHA-256 `f1cb1ea2920c62c781f317b52ba281c2a7df72f626638a4aab71ff8d2dd47ead`.
- Current PE verifier blob: `3606b57920043882a2277ad41fd0e0578156944a`; Windows baseline runner reported verifier SHA-256 `8efec55da3a1614f30272227f8d8158710337cb06148fb7f98b8fa2ff013a3de`.
- Stage 7A test blob `80d8df1c9a6da7c8fb6f2b414c2929f07ba44804` and workflow blob `2b982f0165495854b52d346637e457932a5b0271` match between default and PR #11.
- Static review confirms the Stage 7A parser accepts if/else and while with integer conditions, supports the six signed integer comparisons, rejects chained comparisons, and uses signed SETcc plus MOVZX. The emitter uses TEST/JZ and JMP rel32 labels through the existing code-fixup pass. The machine-code tests verify opcode byte-pattern presence; they do not independently decode every rel32 displacement and validate its destination.
- The baseline runner pins the original archive SHA-256 `0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164` and bundle SHA-256 `3dd1d7417874159c0bc625edbbc1e8cee1ae7d8a6ea42f30b4dd80ba92102748`. It verifies the compressed bundle and member hashes embedded in that bundle, but does not read the original `SHA256SUMS.txt`; the manifest's `members_verified_against_original_sha256_manifest` field is not enforced by the runner. The separate R25-R4 archive comparison remains NOT RUN (archive SHA-256 `CA01AEACB2E35C6E8039E58F15202A01399DAEA3E0A24E7B4D357772C8EF1274`).
- PR #5 remains proposal-only. Its tests use constant literal left operands for short-circuit skip/evaluate cases; add dynamic-variable-left side-effect cases. Add explicit Boolean function argument/return rejection tests, deeper nested-loop cases, and a rel32 target decoder. Keep the function ABI integer-only until a separate ABI design is accepted.
- PR #7 is not an AI source-generating agent. Its Sharnou program checks workspace files, probes child exit-code propagation, and launches the Stage 7A PowerShell regression suite. Its `sh_dev_run_process` accepts a command-line string (maximum 1023 bytes), calls CreateProcessA, inherits standard handles and waits indefinitely; no command allowlist, sandbox, timeout, job-object process-tree containment or cancellation is present. Do not expose it to model-generated commands before a reviewed execution policy exists.

### Build/runtime classification and next dependency
- Evidence: WINDOWS CI PASS for default Stage 7A, PR #6 / PR #11 baseline and Stage 7A, PR #5 candidate tests, and PR #7 native test-orchestrator build/runtime. USER-REPORTED WINDOWS PASS remains the evidence class for earlier M1-M6 user-local runs. Source review is REPOSITORY PRESENT / STATIC REVIEWED. Assistant-side local Windows execution: NOT RUN.
- Native self-hosted `SharnouCompiler.exe`: NOT BUILT / NOT RUN. PR #7's native DevAgent artifact is PR-only and is a regression orchestrator, not an AI developer.
- Issue #1 ABI gates remain OPEN: large-frame stack probing, PE unwind metadata, runtime nonvolatile-register/RSP/stack-argument sentinels, and generic checked Windows API-call marshalling. Persistent agent worker/checkpoint/recovery, model connectivity, source generation, Windows-host deployment and restart proof are NOT IMPLEMENTED / NOT RUN.
- No compiler, verifier, test, build-script, runtime, Engine or game source changes were made. No workflow was dispatched. The only intended writes in this session are the authorized status documents and issue records.
- Do not update the accepted development plan: 7B remains unaccepted. Next dependency order is normal human review/integration decision for PR #11 (never auto-merge), complete the R25-R4 file-by-file comparison and retain the Issue #1 ABI gate; only then create a fresh isolated 7B branch and require 83 + 23 + all 7B cases on one exact commit. Before any autonomous agent code execution, design and review a bounded process policy, durable worker/checkpoint/recovery, audit trail and restart test.


## DevAgent autonomy architecture session - 2026-11-24

### User request
The user requested SharnouDevAgent be advanced from a simple test orchestrator to a high-capability development agent: internet/local search, read/download/learn, structured reasoning and planning, specialist agent creation/editing, bug solving and bounded automatic correction, authorized reverse engineering, and optional second opinions from ChatGPT/OpenAI or Perplexity, without requiring those services for local operation.

### Repository preflight and exact source audit
- Mandatory read-first documents read from the current branch: `AGENTS.md`, `AI_START_HERE.md`, `Docs/AI-SESSION-STATE.md`, `Docs/AI-DEVELOPMENT-PLAN.md`, `Docs/AI-ISSUE-REGISTER.md`, and `README.md`.
- Starting default branch HEAD: `cf8a9cd26cf3819d1ee3156155eafa5259c39b05`.
- Current Stage 0 compiler blob `ee01ef77b068df5d149934fbf463c43b34c54bf3` does not contain `sh_dev_run_process`, `CreateProcessA`, or `GetExitCodeProcess`. The DevAgent native test utility is only on open draft PR #7's `automation/sharnou-dev-agent-native` branch.
- PR #7's `Examples/DevAgent.sharnou` checks workspace files, probes child exit-code propagation, and launches the Stage 7A PowerShell regression suite. Its own PR description explicitly states it is a native test/development orchestrator, not an AI source-generating agent.
- PR #7 branch compiler blob `86d9d25350d581b165ee79b0664f8b6640e6408b` implements `sh_dev_run_process(String)->Integer` using `CreateProcessA`, waits with `WaitForSingleObject(INFINITE)`, returns the child code with `GetExitCodeProcess`, and uses a fixed 1024-byte command buffer. Static inspection found no executable allowlist, structured argument vector, timeout, cancellation, Job Object process-tree containment, restricted-token/AppContainer policy, or durable task journal. Do not expose this interface to model-generated command strings.
- PR #7 remains an open draft according to the repository status record. Its Windows run `44758761226` passed as a test orchestrator and uploaded artifact `14654214120`; this is not evidence of AI code generation or autonomous repair.
- The current plan/state still record the frozen 83-case M1-M6 suite as absent from default pending normal PR #11 integration, M7A as Windows-CI tested but not separately user-locally recorded in that state, and ABI issue #1 as open. These preconditions remain material to compiler-controlled autonomy.

### Persisted design
- Added `Docs/SHARNOU-DEVAGENT-AUTONOMOUS-ARCHITECTURE.md` (commit `0e05166c1ef284af9ccdc3ecb2ada19262364c58`).
- Added a README roadmap link (commit `3d8fb0bacb01cf82730d904d1cc2a40f0290765e`).
- Created tracking issue [#14](https://github.com/Sharnou/Sharnou-Compiler/issues/14).
- The architecture specifies an in-process Sharnou-owned local inference runtime, typed tool registry, safe process broker, native WinHTTP search/fetch/download, quarantine/hash/provenance, local knowledge index, task graph and evidence journal, declarative agent manifests, staged patch/rollback loops, authorized static PE/x64 reverse engineering, and optional OpenAI Responses / Perplexity Agent API adapters.
- Remote provider calls are optional. A local model and its weights are required for generative offline reasoning; retrieval memory alone is not model training. Local operations must work with networking disabled.
- Agent-generated operations are limited by capability and workspace policy. No unrestricted shell, privilege escalation, silent policy changes, auto-execution of downloads, auto-merge, or auto-release. External API credentials must be protected with Windows Credential Manager or DPAPI and must not be exposed to prompts/logs.

### Changed paths and execution evidence
- Changed only documentation/tracking: `Docs/SHARNOU-DEVAGENT-AUTONOMOUS-ARCHITECTURE.md`, `README.md`, `Docs/AI-DEVELOPMENT-PLAN.md`, `Docs/AI-SESSION-STATE.md`, `Docs/AI-ISSUE-REGISTER.md`, and issue #8/#14 records.
- No compiler, PE verifier, example, test fixture, build script, workflow, Engine, IDE, or game source was modified. No branch/PR was merged, no workflow was dispatched, and no Windows build or native test was executed by the assistant.
- Evidence classification: REPOSITORY PRESENT / STATIC REVIEWED for the existing DevAgent code and architecture proposal; WINDOWS CI PASS (historical PR #7 test-orchestrator run only); NOT IMPLEMENTED / NOT RUN for the autonomous AI agent and local LLM runtime.

### Dependency-ordered next actions
1. Keep the 83-case restoration/provenance gate and issue #1 ABI audit open; no autonomous compiler write access until these gates are reconciled.
2. Design/implement Phase B process broker first: typed executable IDs and argument arrays, canonical workspace roots, hash allowlists, timeouts/cancellation, process-tree containment, bounded I/O, and negative tests. Do not reuse PR #7's raw command-line API for model-directed execution.
3. Implement native research/read/download and quarantine with host policy and integrity evidence.
4. Build one supported Sharnou-owned local model inference path and prove offline operation with model-file hash and golden-vector tests.
5. Add task planning, evidence memory/restart recovery, agent manifest factory, bounded repair/rollback, and static reverse-engineering tools.
6. Add optional remote AI adapters only after local mode is independently functional and credential/redaction tests pass.

This session is architecture and governance only; it is not a claim that SharnouDevAgent has gained these capabilities.


## Scheduled audit - 2026-11-24 08:15 Africa/Cairo

### Live repository and pull-request state

- Repository: `Sharnou/Sharnou-Compiler`; default branch: `Sharnou-Compiler`.
- Starting default HEAD: `ff24777d241332ffc5a6a43d16cc688ff9f4dff7`.
- The mandatory current-branch documents were read: `AGENTS.md`, `AI_START_HERE.md`, `Docs/AI-SESSION-STATE.md`, `Docs/AI-DEVELOPMENT-PLAN.md`, `Docs/AI-ISSUE-REGISTER.md`, `README.md`, and the renderer roadmap. Directly relevant compiler, verifier, Stage 7A/7B tests, workflow, baseline runner/manifest/payload metadata, DevAgent prototype, architecture, issues and PR discussions were inspected.
- PR #4: OPEN / UNMERGED, roadmap proposal, head `c80828005c069956dca4ab3b045adc8afcce397b`.
- PR #5: OPEN / UNMERGED, unaccepted 7B proposal, head `0b8dee87b699eabcaaac37f111686231fb29a82c`; compare 2 ahead / 46 behind.
- PR #6: OPEN / UNMERGED, frozen baseline restoration, head `9dfe1bc09685a6f7deb9d29b5192b1aae0686039`; compare 15 ahead / 46 behind. Do not merge this PR by automation.
- PR #7: OPEN / DRAFT, native test orchestrator, head `ac3849800412b1208acb540ef090ffb3ac0455ca`; compare 9 ahead / 46 behind.
- PR #11: OPEN / UNMERGED, fresh baseline integration candidate, head `135b7eec7bf13fc147756dfaeeb3f92eab57a250`; compare 7 ahead / 9 behind. Its diff remains exactly the five baseline paths. The nine commits by which it is behind are documentation-only: compare from its merge base `45c83e1941fd74ca1ce94a4f0bc9ffe72a43efe3` to current default changes only the AI plan, issue register, session state, DevAgent architecture document, and README.
- PR #13: OPEN / DRAFT, documentation-only reverse-engineering capability proposal, head `43d2447cdbadb6280fbcc3b190c666c07b97b352`; compare 2 ahead / 5 behind.
- Issues #1, #8, #9, #10, #12 and #14 remain OPEN. No issue state was changed.

### Windows Actions evidence

- Default branch run [45291564684](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45291564684), exact HEAD `ff24777d241332ffc5a6a43d16cc688ff9f4dff7`, job `windows-stage7a` (`138101331576`): SUCCESS. Source encoding/no-BOM PASS; Stage 7A 23 passed, 0 failed, 23 total (8 positive runtime, 12 negative diagnostics, 3 instruction/branch checks). The workflow log did not separately print a numeric PowerShell process exit code; the Actions step and job concluded success.
- PR #6 latest same-head Windows runs remain [44700641397](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44700641397), job `136468493547`, SUCCESS, frozen baseline 83/83; and [44700641419](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44700641419), job `136468505598`, SUCCESS, Stage 7A 23/23. Both were attempt 2 on PR #6 head `9dfe1bc09685a6f7deb9d29b5192b1aae0686039`.
- PR #11 same-head Windows runs [45004395351](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45004395351), job `137152637466`, SUCCESS, 83/83; and [45004395353](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45004395353), job `137152637335`, SUCCESS, Stage 7A 23/23. Both ran on exact PR #11 head `135b7eec7bf13fc147756dfaeeb3f92eab57a250`, so the 83-case suite and Stage 7A passed on one exact commit. Suite totals: Stage 2 25, Stage 4 20, PE verifier 4, Stage 5 25, Stage 6 9; 83 passed, 0 failed. The case-intent split is 36 positive / 47 negative; the runner does not emit a separate skipped counter, and all 83 inventory cases are accounted for.
- The five baseline file blobs on PR #11 are identical to PR #6: workflow `c6a27e24a7d0bad9eaf554bb59c1d81e0f865c47`, graphics module `6644243df729fc0334b617231e40b3496e15016d`, payload `d2c1faa72e702d0575ac1623d89b56c087edddb8`, runner `1bc252b197ba244ea9910ad67b4b8b3cd141138d`, manifest `bbf9a2beb87b84bb51261a28268247d96419424c`. The compiler, verifier, root test runner, Stage 7A test and Stage 7A workflow blobs on current default are identical to PR #11 and PR #6.
- PR #5 run [44693097619](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44693097619), job `136143353548`, SUCCESS: Stage 7A 23/23 and proposed Stage 7B 32/32 (15 positive runtime, 13 negative diagnostics, 4 instruction-pattern checks). It did not run the 83-case baseline and is not acceptance evidence for current default.
- PR #7 run [44758761226](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44758761226), job `136467612083`, SUCCESS: built and PE-verified the native DevAgent test utility, ran it, verified intentional child exit code 7 propagation, and reported DevAgent process exit code 0. Artifact ID `14654214120`; artifact ZIP SHA-256 `94a10a4ac3cb48f09c70497f2f9b6f63c46d8eaf183ed987e5a97d39d6aec8d1`.
- PR #13 documentation-only run [45286151951](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45286151951), job `138082870219`, SUCCESS; Stage 7A 23/23. No code was changed by that PR.
- PR #4 earlier roadmap workflow run `44594385914` concluded success at its recorded head; no new PR #4 workflow was dispatched.

### Compiler, baseline and Milestone 7B audit

- Current compiler SHA-256, reported by the same-source Windows baseline job: `f1cb1ea2920c62c781f317b52ba281c2a7df72f626638a4aab71ff8d2dd47ead`. Current PE verifier SHA-256: `8efec55da3a1614f30272227f8d8158710337cb06148fb7f98b8fa2ff013a3de`. Current Stage 7A test Git blob: `80d8df1c9a6da7c8fb6f2b414c2929f07ba44804`; previously recorded content SHA-256: `ffd8a3518d8fc943adb97e319a29a8822d4e5c409226597d0010b40da23eae05`.
- Stage 7A source review confirms six signed SETcc comparisons normalized by MOVZX, conditional TEST/JZ and JMP rel32 code fixups, unresolved-label rejection, and signed-32-bit displacement bounds. Existing three machine-code checks detect instruction patterns but do not independently validate each branch destination. This is a test-strengthening gap, not a reproduced runtime defect.
- The 83-case baseline is still absent from default. Original M6 archive SHA-256: `0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164`; compressed payload SHA-256: `3dd1d7417874159c0bc625edbbc1e8cee1ae7d8a6ea42f30b4dd80ba92102748`; recorded original `SHA256SUMS.txt` SHA-256: `61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9`. The runner verifies the pinned bundle and each restored member against hashes embedded in the payload, but does not independently read/verify the original `SHA256SUMS.txt`. The manifest currently says members were verified against that original manifest; the runner does not enforce that claim. The separate R25-R4 archive comparison (SHA-256 `CA01AEACB2E35C6E8039E58F15202A01399DAEA3E0A24E7B4D357772C8EF1274`) remains NOT RUN.
- PR #5 remains a proposal only. Its dynamic short-circuit lowering uses conditional branches, but the existing side-effect tests use literal left operands; add variable-left skip/evaluate cases for both AND and OR. Add explicit negative tests for Boolean function arguments and Boolean returns while the function ABI remains integer-only; add a deeper nested-loop case; and replace opcode-presence-only checks with a linker fixup self-check that decodes each emitted rel32 displacement and verifies its target label lies within .text. The existing nested-loop test does exercise innermost-loop break/continue.
- Static correction: `Get-ConstantValue` visits the right subtree when the logical left operand is dynamic in order to validate constant arithmetic. This is not proof that the runtime evaluates the RHS and is not a reproduced short-circuit defect; treat it as compile-time validation policy. The concrete gap is the absence of dynamic-left runtime tests.
- Minimum acceptance for a fresh 7B candidate: frozen M1-M6 83 + Stage 7A 23 + existing Stage 7B 32, plus the new required tests, all on one exact Windows commit with zero failures and zero skipped cases. Do not reuse or merge the stale PR #5 branch as the current implementation.

### Native compiler and SharnouDevAgent state

- PR #7 generated native AMD64 PE32+ `SharnouDevAgent.exe` SHA-256 `9F128ED96972858B13C763B4324813B3D6A1970737F2403C10C70717CE947341` on the Windows runner. It is a native test orchestrator only: workspace checks, child-process exit-code propagation, and a Stage 7A regression launch. It is not present on default and does not generate or edit source.
- The PR #7 process intrinsic accepts a raw command string, calls CreateProcessA, inherits standard handles, and waits with INFINITE. There is no allowlist, structured argument boundary, workspace sandbox, timeout/cancellation, Job Object process-tree containment, or output bound. It must not receive model-generated commands.
- Native self-hosted `SharnouCompiler.exe`: NOT BUILT / NOT RUN. Autonomous AI source generation, local inference, durable worker/checkpoint/recovery, deployment and restart proof: NOT IMPLEMENTED / NOT RUN. The architecture document and issue #14 are proposals, not implementation evidence.
- Historical ABI gates in issue #1 remain open: large-frame stack probing, PE unwind metadata, nonvolatile-register/RSP/argument runtime probes, and generic checked Windows API marshalling.

### Scope and next bounded task

- No compiler, verifier, test, fixture, build script, runtime, Engine, IDE, game or workflow source changes. No workflow dispatch, PR creation/modification/merge, deployment, or local Windows execution. The accepted development plan is unchanged because 7B and the additional DevAgent capabilities remain unaccepted proposals.
- Evidence: USER-REPORTED WINDOWS PASS (historical M1-M6 report); WINDOWS CI PASS (default 7A 23/23; PR #11 same-head 83/83 + 7A 23/23; PR #6 83/83 + 7A 23/23; PR #5 proposal 7A 23/23 + 7B 32/32; PR #7 native test orchestrator; PR #13 docs-only workflow); REPOSITORY PRESENT / STATIC REVIEWED (current compiler, baseline runner/manifest, 7B proposal and DevAgent architecture); NOT RUN (R25-R4 archive comparison, ABI runtime probes, user-local 7A acceptance, native self-hosted compiler, autonomous AI agent); BLOCKED (default baseline integration and remaining provenance/ABI gates).
- Next bounded task: obtain normal human review for PR #11 without automated merge; complete the independent R25-R4 archive comparison and resolve the original SHA256SUMS provenance discrepancy. Then complete the ABI gate plan. Only after explicit 7B scope approval, prepare a fresh isolated patch from the then-current default and require the combined baseline + 7A + 7B suite on one exact commit.


### Post-status documentation CI verification - 2026-11-24

The two status-only commits above triggered the existing push workflow; both completed successfully:
- Run [45340099960](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45340099960), exact commit `1d55cd00d93e60d0c57bf5be180b7afe229d2a3d`, job `windows-stage7a` (`138261413749`): SUCCESS; source encoding PASS; Stage 7A 23 passed, 0 failed, 23 total.
- Run [45340141791](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45340141791), exact commit `f4c018f171b45e997615b7e933281a0401804e43`, job `windows-stage7a` (`138261550209`): SUCCESS; source encoding PASS; Stage 7A 23 passed, 0 failed, 23 total.
- These are documentation-only follow-up CI checks, not new compiler-source, baseline, or 7B runs. The PowerShell test step did not print a separate numeric process exit code; the step and job concluded success.
- GitHub issue #8 was updated with the same follow-up evidence. No issue state changed.


## Scheduled audit update - 2026-11-25 08:47 Africa/Cairo

### Live repository and branch state
- Repository: `Sharnou/Sharnou-Compiler`; default branch: `Sharnou-Compiler`.
- Starting HEAD: `b817cc59f281a732f0e4759be87a00ec7ef63df6`. This is the current branch ref verified immediately before this status update.
- The latest default-branch Stage 7A workflow is [45340141791](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45340141791), SUCCESS on parent commit `f4c018f171b45e997615b7e933281a0401804e43`. It ran 23/23 (8 positive, 12 negative, 3 instruction checks). Current HEAD `b817cc5` has no run attached (GitHub returned zero runs for that exact SHA); it is a status-only `[skip ci]` commit after the tested parent.
- Current HEAD, tested parent `f4c018f`, and PR #11 head `135b7eec7bf13fc147756dfaeeb3f92eab57a250` have identical Git blobs for `Stage0/SharnouCompiler.ps1`, `Tools/SharnouPEVerify.ps1`, `Test.ps1`, `Tests/Test-Stage7A.ps1`, and `.github/workflows/stage7a-control-flow.yml`.
- Current blob IDs: compiler `ee01ef77b068df5d149934fbf463c43b34c54bf3`; verifier `3606b57920043882a2277ad41fd0e0578156944a`; root runner `699eb04aefdf1149aa5807107ce351f8c2aae676`; Stage 7A test `80d8df1c9a6da7c8fb6f2b414c2929f07ba44804`; workflow `2b982f0165495854b52d346637e457932a5b0271`.
- Windows CI source SHA-256 values from the same-source PR #11 baseline run: compiler `f1cb1ea2920c62c781f317b52ba281c2a7df72f626638a4aab71ff8d2dd47ead`; PE verifier `8efec55da3a1614f30272227f8d8158710337cb06148fb7f98b8fa2ff013a3de`.

### Current pull-request inventory
All remain OPEN / UNMERGED; no PR was modified or merged.
- PR #2 release database/publisher: head `4f16c9426cd51ad3bdfe97e7f1691a8fa26e218f`, 10 ahead / 56 behind.
- PR #4 roadmap/automation proposal: head `c80828005c069956dca4ab3b045adc8afcce397b`, 5 ahead / 49 behind.
- PR #5 7B candidate: head `0b8dee87b699eabcaaac37f111686231fb29a82c`, 2 ahead / 49 behind; not user-accepted.
- PR #6 frozen baseline restoration: head `9dfe1bc09685a6f7deb9d29b5192b1aae0686039`, 15 ahead / 49 behind. It remains open and must not be merged by automation.
- PR #7 native DevAgent test orchestrator: draft, head `ac3849800412b1208acb540ef090ffb3ac0455ca`, 9 ahead / 49 behind.
- PR #11 preferred baseline integration candidate: head `135b7eec7bf13fc147756dfaeeb3f92eab57a250`, 7 ahead / 12 behind. Its five-file baseline diff is unchanged; the 12 commits behind are documentation-only. It remains open for normal human review, not automatic merge.
- PR #13 reverse-engineering audit documentation: draft, head `43d2447cdbadb6280fbcc3b190c666c07b97b352`, 2 ahead / 8 behind.

### Windows workflow evidence and test accounting
- Default Stage 7A: run [45340141791](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45340141791), job `138261550209`, SUCCESS; 23 passed, 0 failed, 23 total. The log includes ASCII/no-BOM PASS. No explicit process exit code is printed; the job completed successfully.
- PR #6 exact head: [44700641397](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44700641397), attempt 2, SUCCESS, 83/83; and [44700641419](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44700641419), attempt 2, SUCCESS, Stage 7A 23/23.
- PR #11 exact head: [45004395351](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45004395351), SUCCESS, 83/83; and [45004395353](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45004395353), SUCCESS, Stage 7A 23/23. Both tested the same exact PR head.
- PR #5 old candidate: [44693097619](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44693097619), SUCCESS; Stage 7A 23/23 and proposed Stage 7B 32/32 (15 positive runtime, 13 negative diagnostics, 4 instruction-presence checks). It did not run the 83-case baseline.
- PR #7 native utility: [44758761226](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44758761226), attempt 2, SUCCESS. It built and ran the native utility, re-ran Stage 7A 23/23, verified child exit code 7 propagation, and reported DevAgent process exit code 0. Artifact ID `14654214120`.
- PR #13 documentation branch: [45286151951](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45286151951), SUCCESS, Stage 7A 23/23; this is not new implementation evidence.
- Frozen M1-M6 accounting: Stage 2 25, Stage 4 20, PE verifier 4, Stage 5 25, Stage 6 9 = 83. Case-intent classification is 36 positive / 47 negative, inferred from case names; the manifest records suite totals only. The Windows runner reports 83 passed and 0 failed; it does not separately print a skipped count.
- Stage 7A accounting: 8 positive, 12 negative, 3 instruction checks = 23. The Windows log reports 23 passed, 0 failed.
- Stage 7B candidate accounting: 15 positive, 13 negative, 4 instruction checks = 32. The Windows log reports 32 passed, 0 failed.

### Baseline provenance audit
- PR #11 runner blob: `1bc252b197ba244ea9910ad67b4b8b3cd141138d`; manifest blob: `bbf9a2beb87b84bb51261a28268247d96419424c`.
- Frozen M6 archive SHA-256: `0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164`; compressed payload SHA-256: `3dd1d7417874159c0bc625edbbc1e8cee1ae7d8a6ea42f30b4dd80ba92102748`; original `SHA256SUMS.txt` digest: `61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9`.
- Reconfirmed: the runner verifies the compressed payload and each member against the hash embedded inside that payload. It does not load or independently verify the original `SHA256SUMS.txt`, despite manifest field `members_verified_against_original_sha256_manifest: true`. This is a provenance-verification gap, not a failed 83-case test.
- R25-R4 archive SHA-256 remains `CA01AEACB2E35C6E8039E58F15202A01399DAEA3E0A24E7B4D357772C8EF1274` (611 entries per issue #1). The Library search found related reports and checksum sidecars but not the archive bytes. No archive download was attempted under the no-download constraint; the file-by-file comparison remains NOT RUN. Issue #9 stays OPEN.
- PR #11 still has the five baseline files only on its feature branch. The 83-case baseline is not integrated into default.

### Milestone 7B proposal audit (no implementation)
- PR #5 remains an old, unaccepted candidate. Its 7B compiler blob is `e884d5223bad5e8fdbb048c5414bc547c4d22ada`; its test blob is `0c0bdbf2b8ec23b1445329b86d9d94b8653e7aed`.
- The four short-circuit side-effect tests use literal left operands (`false &&`, `true ||`, `true &&`, `false ||`). Add runtime tests with Boolean variables on the left for both skip and evaluate paths of AND and OR.
- The implementation emits runtime conditional branches for logical expressions. The `Get-ConstantValue` pass visits a dynamic-left RHS for compile-time constant-arithmetic validation; this is not proof that the runtime evaluates the RHS and no runtime short-circuit defect was reproduced.
- Function parameters are implicitly Integer and function return expressions are explicitly required to be Integer. Boolean arguments/returns should remain rejected while the ABI is integer-only, but the current suite lacks dedicated negative cases for those two contracts.
- The existing nested loop test covers two loop levels. Add a three-level case that proves innermost break/continue do not corrupt parent-loop targets.
- Existing machine checks search for `0F 84`, `0F 85`, `E9`, and `C3` byte patterns; they do not decode rel32 displacements or verify branch destinations/instruction boundaries.
- Minimal proposed test expansion: four dynamic-variable-left short-circuit runtime cases, two Boolean function ABI rejection cases, and one deeper nested-loop runtime case. This would raise the candidate suite from 32 to 39 (20 positive, 15 negative, 4 strengthened machine checks). Require 83 + 23 + 39 = 145 result records on one exact Windows commit before acceptance. This is a proposal only, not an accepted milestone or a test result.
- Do not use PR #5 as a direct implementation base without reconciling its 49-commit divergence. A fresh isolated branch is required after the baseline dependency and explicit implementation authorization.

### Native SharnouDevAgent state
- PR #7 run [44758761226](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44758761226) built a genuine AMD64 PE32+ utility with SHA-256 `9F128ED96972858B13C763B4324813B3D6A1970737F2403C10C70717CE947341`; artifact ZIP ID `14654214120`. The utility process exited 0 and correctly propagated child exit code 7.
- This is a Stage 0 bootstrap-generated native test orchestrator, not a Sharnou-compiled self-hosted compiler or AI source-generating agent.
- No native `SharnouCompiler.exe`, local model inference, autonomous source generation, persistent worker, checkpoint/recovery, Windows-host deployment, or restart proof exists in the verified evidence.
- PR #7 uses a free-form command string with `CreateProcessA` and indefinite wait. No reviewed executable allowlist, typed argument boundary, workspace sandbox, timeout/cancellation, Job Object process-tree containment, or output limit is present. Do not pass model-generated commands to it.

### Evidence classification and work performed
- WINDOWS CI PASS: runs 45340141791, 44700641397, 44700641419, 45004395351, 45004395353, 44693097619, 44758761226, and 45286151951 as described above.
- USER-REPORTED WINDOWS PASS: historical M1-M6 acceptance remains user-reported; no new local execution is claimed.
- REPOSITORY PRESENT / STATIC REVIEWED: current compiler, verifier, 7A tests, baseline runner/manifest, 7B candidate, DevAgent architecture and PR diffs.
- NOT RUN: assistant-side Windows execution, R25-R4 byte comparison, user-local M7A run, ABI runtime sentinels/stack-probe/unwind tests, native self-hosted compiler, and autonomous-agent restart/deployment tests.
- BLOCKED: baseline PR integration/provenance and the outstanding Windows x64 ABI gate in issue #1.
- No compiler, verifier, test, fixture, build script, runtime, Engine, IDE, or game source changed. No workflow was dispatched. No PR was created, edited, merged, or rebased.
- Only this status record is being appended to `Docs/AI-SESSION-STATE.md`; issue #8 is updated separately. The issue register and accepted development plan remain unchanged because no blocker status or accepted scope changed.

### Next bounded task
Normal human review of PR #11 remains the integration decision; do not auto-merge. Complete the R25-R4 comparison only when the archive bytes are supplied through an approved accessible source, and retain issue #1 ABI gates. After the baseline dependency is accepted and the user explicitly authorizes implementation, start a fresh isolated 7B branch with the proposed 39-case coverage and same-commit 145-case Windows gate. DevAgent process-broker security work must precede model-controlled execution.


## Manual DevAgent audit - 2026-11-25 16:45 Africa/Cairo

- Repository: `Sharnou/Sharnou-Compiler`; branch: `Sharnou-Compiler`; starting HEAD: `2dfceaa72b609fd3b8f839605ee5582e7b686151`.
- Read the current `AGENTS.md`, `AI_START_HERE.md`, `README.md`, all six files in `Docs/`, the current open issue set, and the relevant PR #7 / PR #13 context before acting.
- Default-branch source audit: no `DevAgent/` source tree, no `Examples/DevAgent.sharnou`, no `Tests/Test-DevAgent.ps1`, and no `sh_dev_run_process` / `CreateProcessA` DevAgent intrinsic exists on the default branch. The only native DevAgent source reviewed is on stale, open, draft PR #7.
- PR #7 is `automation/sharnou-dev-agent-native`, head `ac3849800412b1208acb540ef090ffb3ac0455ca`; compare to current default is DIVERGED, 9 commits ahead / 50 behind, 9 changed files, and GitHub reports it not mergeable. It must not be treated as the current implementation or merged as-is.
- PR #7 security defects confirmed in its source: `sh_dev_run_process(String)` passes a free-form command line to `CreateProcessA`; the caller can choose the executable and arguments; standard handles are inherited; the wait uses `WaitForSingleObject(INFINITE)`; there is no executable registry/hash allowlist, argument schema, workspace-root confinement, bounded output capture, timeout/cancellation, Job Object process-tree containment, or restricted execution boundary. Do not pass model-generated text to this function and do not rerun this prototype before replacing that interface.
- The only recorded native DevAgent run is Windows Actions run [44758761226](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44758761226), job `136467612083`, on the stale PR #7 head. It succeeded at building and launching a 2,556-byte artifact; the utility propagated child exit code 7, ran the Stage 7A suite twice (23/23 each time), reported its own exit code 0, and uploaded artifact `14654214120`. Its actual response contains `Self-hosted native SharnouCompiler.exe: NOT YET IMPLEMENTED` and `SharnouDevAgent result: PASS`. That PASS means only that the fixed regression-orchestration demonstration completed; it is not an AI-generated diagnosis, source patch, autonomous repair, local inference result, or self-hosting result.
- Issue #14 remains an architecture/implementation request, not an implementation: local inference, planner, durable evidence/task memory, agent profiles, autonomous patch/rollback, and restart recovery are not present. Issue #12 remains a proposal for read-only PE/DLL/shader analysis; no analyzer implementation was found on default.
- Blocking prerequisites remain unchanged: issue #9 / PR #11 still holds the 83-case baseline outside default and requires human review plus the outstanding provenance comparison; issue #1 remains open for large-frame stack probing, PE `.pdata`/`.xdata` unwind metadata, runtime nonvolatile-register/RSP/argument probes, and checked generic API-call marshalling. The DevAgent architecture explicitly requires these preconditions before model-controlled process execution.
- No safe DevAgent implementation was available to execute on the default branch. The old PR #7 workflow was not rerun because doing so would execute its unbounded free-form process runner. No compiler, test, workflow, runtime, or Engine source was modified; no process was launched; no workflow was dispatched; no PR was edited, rebased, or merged.
- Evidence classification: **REPOSITORY PRESENT / STATIC REVIEWED** for the current docs, issue/PR state, and PR #7 source; **WINDOWS CI PASS** for historical run 44758761226 on PR #7 only; **NOT RUN** for any current-default DevAgent, local model, source generation, autonomous repair, timeout/cancellation, sandbox, restart recovery, or PE reverse-engineering execution; **BLOCKED** for safe implementation pending issue #9 and issue #1 gates.
- Next bounded dependency: complete normal human review/integration and provenance work for the frozen baseline, close the ABI gates with Windows runtime evidence, then start a fresh feature branch for the typed, allowlisted process broker and its adversarial tests. Only after those gates should research/knowledge, local inference, planning/subagents, bounded repair, and the optional reverse-engineering/provider phases proceed.


### Automatic documentation-push CI follow-up - 2026-11-25

- The two status-document commits above automatically triggered the existing default-branch Stage 7A workflow; this was not a manual workflow dispatch and did not run DevAgent.
- [Run 45638617425](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45638617425), exact commit `fe368f37eb4204f8eb568f933a9c684a3b22e5f3`: Windows job succeeded; ASCII/no-BOM PASS; Stage 7A 23 passed, 0 failed, 23 total.
- [Run 45638680338](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45638680338), exact commit `6899a086bb9b212a7a1e714d1e8fba375ae28fb6`: Windows job succeeded; ASCII/no-BOM PASS; Stage 7A 23 passed, 0 failed, 23 total; job exit was successful.
- These were documentation-only follow-up runs. They do not rerun PR #7, do not build or launch SharnouDevAgent, and do not close issue #1, #9, #12, or #14. The historical DevAgent response remains the output recorded under run 44758761226.


## DevAgent reverse-engineering capability request - 2026-11-25 18:26 Africa/Cairo

- User requested a Windows Binary Reverse Engineer capability for SharnouDevAgent covering core modules `KERNEL32.dll`, `USER32.dll`, `GDI32.dll`, `D3D11.dll`, and `DXGI.dll`; optional graphics/text modules `D2D1.dll`, `DWrite.dll`, and `DWMAPI.dll`; system integration modules `SHELL32.dll`, `ADVAPI32.dll`, and `OLE32.dll`; and optional/legacy developer modules `D3D11SDKLayers.dll`, `D3DCompiler_47.dll`, and `D3DCompiler_43.dll`. The user also requires an extensible catalog for additional Windows DLLs required by future compiler/Engine features.
- Read the current `AGENTS.md`, `AI_START_HERE.md`, `Docs/AI-SESSION-STATE.md`, `Docs/AI-DEVELOPMENT-PLAN.md`, `Docs/AI-ISSUE-REGISTER.md`, `README.md`, current compiler and PE verifier, Stage 7A tests, and current issues/PRs/commit evidence.
- Starting default-branch HEAD: `4a1b98cafaf499e5f9046fd56b647c0649602b1b` on `Sharnou-Compiler`. No workflow run is attached to this status-only commit.
- The request maps to existing open issue [#12 - Windows Binary Reverse Engineer capability](https://github.com/Sharnou/Sharnou-Compiler/issues/12), which already specifies read-only PE/COFF inspection, the same Windows DLL families, the D3DCompiler entry points `D3DCompile`, `D3DCompileFromFile`, `D3DDisassemble`, and `D3DCreateBlob`, System32-only allowlisted capability probes, and optional D3D11 debug-layer fallback. The additional owner requirement is that the DLL catalog be data-driven and extensible; new DLLs require an explicit role, required/optional/legacy classification, architecture/OS availability evidence, reviewed export allowlist, ABI signature metadata, and provenance before activation.
- Current default branch still contains no DevAgent source, PE/DLL analyzer, DLL catalog, D3DCompiler/DXBC bridge, or System32 runtime probe. Draft PR #7 remains stale/unmerged and is a fixed test orchestrator only; its free-form `CreateProcessA` runner has no executable allowlist, structured argument boundary, timeout, cancellation, Job Object containment, sandbox boundary, or bounded output. It must not receive model-generated commands.
- The repository has no implemented local inference runtime or source-generating DevAgent. A reverse-engineering analyzer would initially be a deterministic read-only specialist tool, not autonomous reasoning or a self-improving AI model.
- The implementation gates remain open: issue #9 (frozen 83-case baseline not integrated into default and provenance comparison pending) and issue #1 (large-frame stack probing, PE unwind metadata, runtime nonvolatile-register/RSP/argument probes, and generic checked API-call marshalling). The issue #12 comment and the issue #14 architecture require these prerequisites before implementation/integration; no source change was made to bypass them.
- Technical design verified against current Microsoft documentation: use `LoadLibraryExW` with `LOAD_LIBRARY_SEARCH_SYSTEM32` and verify the resolved module path before any known export probe; use `GetProcAddress` only for a fixed reviewed export allowlist. `D3DCompile` and `D3DCompileFromFile` compile HLSL; `D3DDisassemble` disassembles compiled HLSL shader bytecode, not native PE machine code; `D3DCreateBlob` creates an `ID3DBlob`. `D3D11SDKLayers.dll` is optional; requesting `D3D11_CREATE_DEVICE_DEBUG` without the required debug layer causes device creation to fail, so normal non-debug creation must remain the fallback.
- Safe first implementation after the gates: static PE parser and bounded AMD64 decoder; DLL import/export/forwarder/ordinal and metadata catalog; System32-only allowlisted export probes; separate HLSL/DXBC tool using verified D3DCompiler runtime; COM `ID3DBlob` lifetime/size validation; tests for malformed binaries, absent/legacy DLLs, wrong architecture, export absence, HLSL diagnostics, blob lifetime, and debug-layer fallback. Never load an arbitrary analyzed DLL into the DevAgent process or execute an analyzed target by default.
- Evidence classification: REPOSITORY PRESENT / STATIC REVIEWED for the issue/architecture/source audit; NOT IMPLEMENTED / NOT RUN for the reverse-engineering capability and DevAgent runtime; BLOCKED for implementation pending issues #9 and #1. No compiler/DevAgent source, test, workflow, Engine, or IDE source changed; no process was launched and no workflow was dispatched.
- Next action: complete the existing baseline and ABI gates, then start a fresh feature branch for the read-only reverse-engineering tools and capability manifest. The stale PR #7 is not a source base.


## Manual DevAgent / Reverse Engineering Agent repair audit - 2026-11-25 19:30 Africa/Cairo

- User requested an active, high-rigor audit and repair of SharnouDevAgent and the Reverse Engineering Agent, followed by another run.
- Starting repository: `Sharnou/Sharnou-Compiler`; branch: `Sharnou-Compiler`; starting HEAD: `0c5ad2f6e13f7018ada6caf4f7f422f74ebb5203`.
- Re-read the current `AGENTS.md`, `AI_START_HERE.md`, `Docs/AI-SESSION-STATE.md`, `Docs/AI-DEVELOPMENT-PLAN.md`, `Docs/AI-ISSUE-REGISTER.md`, `README.md`, DevAgent architecture, current compiler/PE verifier and Stage 7A test references; inspected the current branch tree, issues #1/#8/#9/#12/#14, PRs #7/#11/#13, and relevant Actions evidence.
- Current default tree contains no DevAgent source directory, `Examples/DevAgent.sharnou`, `Tests/Test-DevAgent.ps1`, process-launch intrinsic, static PE analyzer, DLL catalogue, or D3DCompiler/DXBC analysis implementation. The current Stage 0 compiler has no DevAgent or `CreateProcessA` symbols. The IDE README describes the native compiler bridge, not a DevAgent implementation.
- The only native DevAgent prototype remains draft PR #7, branch `automation/sharnou-dev-agent-native`, head `ac3849800412b1208acb540ef090ffb3ac0455ca`. Against this current default HEAD, the branch is DIVERGED: 9 commits ahead / 54 behind; GitHub marks the PR not mergeable. Its 9-file change set includes an example, test harness and 150-line compiler process intrinsic; it is stale and is not a safe base for repair.
- PR #7's `sh_dev_run_process(String)` passes a caller-controlled raw command-line string to `CreateProcessA` with `lpApplicationName = NULL` and handle inheritance enabled; it waits using `WaitForSingleObject(INFINITE)`. The reviewed implementation has no executable identity/hash allowlist, structured argument schema, canonical workspace-root confinement, environment allowlist, bounded stdout/stderr, timeout/cancellation, Job Object process-tree containment, or restricted execution boundary. This is a security/robustness defect, not a suitable agent process API. Do not pass model-generated strings to it and do not rerun the stale prototype.
- Historical PR #7 Windows run [44758761226](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44758761226) validates only its fixed regression-test orchestrator: child exit-code propagation, Stage 7A tests, utility exit 0 and artifact upload. Its own output says `Self-hosted native SharnouCompiler.exe: NOT YET IMPLEMENTED`. It provides no evidence of AI reasoning, source generation, autonomous repair, reverse engineering, durable task recovery, or a safe process broker.
- The Reverse Engineering Agent is also not implemented on the current default branch. Existing issue #12 is a proposal and acceptance specification only: read-only PE/COFF parsing, bounded AMD64 decoding, imports/exports/relocations/unwind/resources, data-driven DLL catalogue, optional D3DCompiler HLSL/DXBC operations, and System32-only allowlisted API probes. PR #13 is documentation-only; it adds no analyzer or agent source.
- Blocking prerequisites remain open: issue #9 (frozen M1-M6 83-case baseline not integrated into default and R25-R4 provenance comparison not completed) and issue #1 (stack probing, PE unwind metadata, runtime nonvolatile-register/RSP/argument probes, and generic checked higher-arity API-call marshalling). These gates must not be bypassed before model-controlled compiler/process execution.
- Evidence: latest default Stage 7A Windows run [45638680338](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45638680338) passed 23/23 on documentation-only commit `6899a086bb9b212a7a1e714d1e8fba375ae28fb6`; it did not run either agent. PR #7 run [44758761226](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44758761226) is historical orchestrator-only evidence on the stale PR branch. No new agent process, analyzer, executable, workflow or Windows runtime test was run in this session.
- Disposition: REPOSITORY PRESENT / STATIC REVIEWED for the current compiler/repository/PR audit; WINDOWS CI PASS only for the historical Stage 7A and orchestrator runs described above; NOT IMPLEMENTED / NOT RUN for the current DevAgent and Reverse Engineering Agent; BLOCKED for safe model-controlled execution by issues #1 and #9.
- No compiler, verifier, agent, Engine, IDE, example, fixture, test, or workflow source was changed. No PR was rebased, merged or edited; no workflow was dispatched; no external compiler/toolchain was used.
- Next dependency-ordered work: (1) complete normal human review/integration and provenance work for the frozen baseline; (2) close the ABI runtime gates; (3) build and adversarially test a typed, allowlisted process broker with workspace confinement, bounded output, timeout/cancellation, Job Object containment and rollback; (4) implement the read-only PE/DLL/export/relocation/unwind analyzer and separate D3DCompiler shader adapter; (5) integrate local inference/planning and bounded source repair only after the tool and recovery/security gates pass. Keep issues #12 and #14 open.

## Scheduled live compiler and DevAgent audit - 2026-11-26 Africa/Cairo

### Repository and PR state
- Default branch HEAD: `f80dae6fc6efccce84bc733a7529664085b3250e`. Latest default Stage 7A run [45638680338](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45638680338) succeeded 23/23 on `6899a086bb9b212a7a1e714d1e8fba375ae28fb6`; compare shows the three commits to current default changed only `Docs/AI-SESSION-STATE.md`, so compiler/test/workflow blobs are unchanged.
- PR #6 remains OPEN / UNMERGED at `9dfe1bc09685a6f7deb9d29b5192b1aae0686039`, 15 ahead / 55 behind. Latest branch runs [44700641397](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44700641397) (83/83) and [44700641419](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44700641419) (Stage 7A 23/23) succeeded. Do not merge PR #6.
- PR #18, branch `devagent-secure-process-broker-20261126`, remains OPEN / DRAFT at `3cefcd4dc9ecdd68dee137749a1dbd27f145e88c`; compare is 149 ahead / 0 behind with 32 changed paths. The latest head commit is documentation-only; compiler, verifier, fixtures and tests are unchanged from the tested code at `7a15892a944c747f9563961d7c050c909dd3d3a4`.
- PR #5 remains an unaccepted 7B proposal. PR #7 remains the older raw-command DevAgent orchestrator proposal.

### Exact-head Windows CI on PR #18
- [45772673929](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45772673929), `windows-stage7a`, SUCCESS on exact head `3cefcd4d...`: Stage 7A 24/24 (9 positive runtime, 12 negative diagnostics, 3 instruction checks); Stage 5 collection imports 2/2; stack-probe/unwind 6/6; Runtime ABI PASS; DevAgent broker phase-1 PASS (14 named assertions); M1-M6 baseline 83/83; Combined result PASS.
- [45772673986](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45772673986), `windows-m6-83`, SUCCESS on the same exact head: 83/83. Push equivalents [45772670498](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45772670498) and [45772670450](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45772670450) also succeeded on the same commit.
- CI-reported source hashes: Stage 0 compiler SHA-256 `855d4e67b47030557efd7a58945c102eb8b2419cb866ae31e487e74ffe304141`; PE verifier SHA-256 `db360b5ca511119cce5362aa6ce2e74fc4b4d81bcdfbbf668930eb1f9da691df`.
- Earlier run [45771836551](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45771836551) failed at the broker fixture on prior head `4f03b25841dd3e35e48abb6713024a075fdcd08b` with a broker output mismatch. The later single-separator image-suffix correction at `7a15892a...` was followed by successful exact-head runs; current PR18 head adds only documentation.

### ABI and native broker findings
- Stack probe and unwind suite: 6/6 PASS, including a native multi-page frame, both UWOP_ALLOC_LARGE forms, epilogue checks, and two malformed-metadata rejection cases. Runtime ABI PASS covers integer argument values through 16, rejection of 17, RBX/RBP/RSI/RDI/R12-R15 sentinels, live RSP alignment, and higher-arity Win32 probes.
- `Emit-Win64CallIat` is a checked stack-argument emitter for up to 12 typed descriptors with shadow-space reservation and 16-byte alignment. The first four register arguments remain manually prepared at call sites; a complete signature registry/type-driven register-and-stack marshaller is not established. No explicit OS `RtlVirtualUnwind` / exception-dispatch runtime test was found. Keep issue #1 open.
- PR #18 process broker API is typed `sh_dev_run_tool(tool_id, timeout_ms)`, opt-in only via `-EnableDevAgentTools`, with six fixed compiler-owned tools, a pinned manifest, native CNG script hashing, image-derived workspace discovery, reparse checks, absolute System32 PowerShell, suspended child creation, no inherited handles, Job Object assignment before resume, memory/process limits, timeout and descendant termination. Fourteen named broker assertions pass.
- Security acceptance remains incomplete: no restricted token/low-integrity/AppContainer or workspace-only ACL; environment is inherited; no bounded stdout/stderr capture or output cap; no cooperative cancellation; no durable evidence journal/restart recovery; no full ancestor canonicalization or ADS/UNC/device-path rejection. The broker changes process-wide current directory and does not restore it; serialize or eliminate that side effect before concurrent use. Model-generated execution remains disabled.
- The PR18 security design document was updated in its latest docs-only commits to reflect native CNG and image-derived workspace discovery. It still references the earlier tested code head `7a15892a...`, while current head `3cefcd4...` is docs-only.

### Baseline and evidence classification
- M1-M6 inventory: Stage 2 25, Stage 4 20, PE verifier 4, Stage 5 25, Stage 6 9 = 83. The runner reports suite totals, not polarity; prior 36/47 classification is by case intent only.
- Candidate manifest explicitly records `members_verified_against_original_sha256_manifest: false`; the runner verifies the compressed payload and embedded member hashes but does not independently load original `SHA256SUMS.txt`. Original M6 archive SHA-256 `0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164`; payload SHA-256 `3dd1d7417874159c0bc625edbbc1e8cee1ae7d8a6ea42f30b4dd80ba92102748`; original manifest digest `61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9`.
- R25-R4 archive file-by-file comparison (SHA-256 `CA01AEACB2E35C6E8039E58F15202A01399DAEA3E0A24E7B4D357772C8EF1274`) remains NOT RUN. The baseline is not on default.
- Default branch changes made by this run: `Docs/AI-SESSION-STATE.md` and `Docs/AI-ISSUE-REGISTER.md` only. No compiler/verifier/test/build/runtime/Engine/IDE/game source changes, no PR modification, no workflow dispatch, no merge.
- Evidence: WINDOWS CI PASS for default 7A and PR #6 / PR #18 branch tests; REPOSITORY PRESENT / STATIC REVIEWED for compiler, PE and broker design; NOT RUN for R25-R4 comparison, OS unwind walking, user-local retest of PR #18, native self-hosted compiler, local inference, and autonomous-agent restart/deployment.
- Next bounded task: keep PR #18 draft for human review and split its baseline, ABI, and broker work into small reviewable increments; finish provenance and remaining ABI/security gates. Do not start 7B implementation until its scope is explicitly accepted.


## Scheduled live compiler and DevAgent audit - 2026-11-27 08:08 Africa/Cairo

### Repository and branch evidence
- Repository: Sharnou/Sharnou-Compiler; default branch: Sharnou-Compiler.
- Starting default HEAD: 8893ef5156b271132a4104300beb55cac5a74923. The latest default-branch Stage 7A Windows run is 45638680338 on code commit 6899a086bb9b212a7a1e714d1e8fba375ae28fb6: SUCCESS, 23/23 (8 positive runtime, 12 negative diagnostics, 3 instruction checks). The five commits from that tested code commit to current HEAD changed only Docs/AI-ISSUE-REGISTER.md and Docs/AI-SESSION-STATE.md; current Stage0 and PE-verifier blobs are unchanged. Current HEAD itself is a status-only [skip ci] commit and has no attached workflow run.
- Current default Stage0/SharnouCompiler.ps1 Git blob: ee01ef77b068df5d149934fbf463c43b34c54bf3. Current default Tools/SharnouPEVerify.ps1 Git blob: 3606b57920043882a2277ad41fd0e0578156944a. These are Git blob identifiers, not file SHA-256 values.
- PR #6 remains OPEN / UNMERGED at automation/restore-m6-83-regression, head 9dfe1bc09685a6f7deb9d29b5192b1aae0686039; compare is 15 ahead / 57 behind. Latest same-head Windows runs 44700641397 (frozen baseline 83/83, SUCCESS) and 44700641419 (Stage 7A 23/23, SUCCESS). Do not merge PR #6.
- PR #11 remains OPEN / UNMERGED at 135b7eec7bf13fc147756dfaeeb3f92eab57a250; compare is 7 ahead / 20 behind. Its five-file baseline diff is still separate from default.
- PR #5 remains OPEN / UNMERGED and unaccepted at 0b8dee87b699eabcaaac37f111686231fb29a82c. Historical run 44693097619 passed Stage 7A 23/23 and proposed Stage 7B 32/32, but did not run the frozen baseline. No 7B implementation was performed or accepted.
- PR #7 remains a draft native test-orchestrator proposal, not a source-generating AI agent.
- PR #18 remains OPEN / DRAFT / UNMERGED at a8e0ebcf3bfa453cf0011fee673522743e9d300e; branch devagent-secure-process-broker-20261126. It is 197 commits ahead / 2 behind default, changes 48 paths (7,846 additions / 117 deletions), and GitHub reports mergeable=false. The latest head commit is documentation-only; the code/test head is e82826bf889a110d58b46c9427b8e86b672a0a3a. Keep this large candidate draft; do not merge or rebase automatically.

### Latest Windows CI evidence on PR #18 head a8e0ebcf
- Run 45918027351, integrated Stage 7A workflow: SUCCESS. Stage 7A 24/24 (9 positive runtime, 12 negative diagnostics, 3 instruction checks); Stage 5 collection imports 2/2; stack-probe/unwind 6/6; Runtime ABI PASS; DevAgent broker phase-1 PASS; M1-M6 baseline 83/83; Combined result PASS.
- Run 45918027479, standalone frozen M1-M6 baseline: SUCCESS, 83/83.
- Run 45918027377, Phase 2B.4 suspended AppContainer/Job Object fixture: SUCCESS, 41/41 assertions.
- Run 45918027348, Phase 2B.3 AppContainer workspace ACL fixture: SUCCESS, 30/30 assertions.
- Run 45918027504, crash-safe workspace transaction/security suite: SUCCESS, 46/46 assertions.
- Run 45918027532, Windows SDK/API ABI contract: SUCCESS.
- Run 45918027341, integrated AppContainer/ABI fixture: SUCCESS; logs show Phase 2B.2 profile/token fixture 11 assertions, Phase 2B.3 ACL 30 assertions, and Phase 2B.4 Job Object launch 41 assertions.
- The latest Stage 7A integrated job also records Stage 2 25/25, Stage 4 20/20, PE verifier 4/4, Stage 5 25/25 and Stage 6 9/9 as the 83-case baseline. Baseline case-polarity classification 36 positive / 47 negative is by case intent; the manifest stores suite totals rather than polarity.
- Earlier Phase 2B.4 attempts 45917660587 and integrated run 45917660542 failed on prior code head a2e3aae9c89d747c95aa1494b01d04c5bc61f4cd. The job log identifies CreateProcessW failure Win32 203 (ERROR_ENVVAR_NOT_FOUND), process exit 1. Later head e82826bf... passed 41/41 only after the fixed-image fixture used lpEnvironment=NULL. This is a documented test-harness workaround, not a clean-environment fix.

### Phase 2B.4 security boundary and remaining work
- Phase 2B.4 is complete only as a test-only Windows PowerShell/.NET in-memory P/Invoke fixture. It creates a genuine OS AppContainer profile, binds its SID to a per-execution scratch DACL, configures a Job Object (kill-on-close, one active process, 256 MiB per-process memory), launches only absolute System32 whoami.exe suspended, verifies exact Job Object membership and the real child token (AppContainer=1, exact SID, integrity at most Low, zero capabilities), and resumes only after all gates. The fixed child exits 0. Four negative controls never resume and prove termination/reap; ACL rollback and profile cleanup are checked.
- Phase 2B.4 fixture SHA-256: D3D1A1AD09FCA84C41B94D5BFB4B1B555A1E591F06FA75140770078CD7DE1FF9. Workspace transaction SHA-256: B56FFA342C56AD5238F4809D774835029949DE2E97DBD83DE041295A17477586. NativeInterop helper SHA-256: 84D0A64A3AC404FCA0DDBD57980A8A86C069E7F662915241D5DF5F07E5F5CB71. Manifest SHA-256: 6A225C40C6876F9FBC1E81C939E64AE52EC0BA15A4463B19ADB77E4A4E06415D. Fixed System32 whoami.exe SHA-256: 23240EF9F8B0A9A324110B1C2331DE31DC1B0E08F5359CB707E51A939AF56CD3.
- The PR #18 compiler source SHA-256 855d4e67b47030557efd7a58945c102eb8b2419cb866ae31e487e74ffe304141 and verifier SHA-256 db360b5ca511119cce5362aa6ce2e74fc4b4d81bcdfbbf668930eb1f9da691df were recorded by Windows CI on code head 7a15892a944c747f9563961d7c050c909dd3d3a4. The current PR #18 Stage0 and verifier Git blobs are identical to that hashed code head; the latest integrated run independently prints the same verifier SHA-256.
- The production Phase-1 native broker on PR #18 remains distinct from the Phase 2B.4 fixture. Its compiler-emitted launch path still uses CreateProcessA, the caller token, bInheritHandles=FALSE and lpEnvironment=NULL; it assigns a suspended child to a Job Object and enforces timeout/termination, but does not create an AppContainer child or capture stdout/stderr. It changes process-wide current directory and does not restore it. The current AppContainer/ACL/Job Object fixture is not wired into that production emitter.
- The custom explicit CreateProcessW environment remains BLOCKED after Win32 203. The successful fixture inherits the CI environment for the fixed whoami image only. Do not claim a clean environment or production AppContainer process broker.
- Phase 2B.5 is the next bounded design task: STARTUPINFOEX PROC_THREAD_ATTRIBUTE_HANDLE_LIST, exact child-side stdout/stderr write-handle inheritance, non-inheritable parent read handles, STARTF_USESTDHANDLES, concurrent dual-stream draining, a fixed combined byte cap, and Job Object termination on overflow. The handle-list attribute requires bInheritHandles=TRUE; do not combine it with the current no-inheritance setting. Keep the fixture fixed-image/test-only and add positive, negative, flood, simultaneous-stream, handle-isolation, timeout and cleanup assertions. Resolve the explicit-environment failure as a separate prerequisite before production integration.
- The ABI suite remains partially accepted on the open PR only: stack-probe/unwind 6/6 and Runtime ABI PASS. Emit-Win64CallIat supports up to 12 typed stack-argument descriptors, but the first four register arguments remain manually prepared; a complete signature-driven register/stack API marshaller is not established. No OS RtlVirtualUnwind/exception-dispatch runtime test was found. Keep issue #1 open.
- The PR #18 baseline runner explicitly records members_verified_against_original_sha256_manifest=false and does not independently read the original SHA256SUMS.txt. R25-R4 archive file-by-file comparison remains NOT RUN. The 83-case baseline is present and passing on PR #18, not on default.

### Evidence classification and disposition
- WINDOWS CI PASS: default Stage 7A run 45638680338 (23/23 on 6899a086...); PR #6 baseline/7A runs 44700641397 and 44700641419; PR #18 runs 45918027351, 45918027479, 45918027377, 45918027348, 45918027504, 45918027532 and 45918027341.
- REPOSITORY PRESENT / STATIC REVIEWED: current default compiler/verifier, PR #18 production Phase-1 broker and test-only Phase 2B.2-2B.4 fixtures.
- USER-REPORTED WINDOWS PASS: historical M1-M6 results; no new user-local 7A or Phase 2B.4 run was supplied.
- NOT RUN: R25-R4 archive comparison, original SHA256SUMS independent replay, OS unwind walking, clean explicit production environment, production AppContainer broker integration, Phase 2B.5, native self-hosted SharnouCompiler.exe, local inference, persistent worker/checkpoint/recovery, deployment and restart proof.
- BLOCKED: default baseline integration/provenance, full ABI acceptance, clean environment, production AppContainer/handle/output boundary and autonomous-agent acceptance.
- No compiler, verifier, test, fixture, build script, runtime, Engine, IDE or game source was changed. No workflow was dispatched. No PR was created, modified, rebased or merged. Docs/AI-DEVELOPMENT-PLAN.md remains unchanged because 7B and Phase 2B.5 are not newly accepted implementation scope.
- Next dependency-ordered task: prepare Phase 2B.5 as an isolated test-only patch plan, keeping clean-environment remediation separate. Do not enable model-facing execution. Keep 7B unaccepted until baseline/provenance and ABI dependencies are reconciled.


## Milestone 7B candidate static audit - 2026-11-27 08:08 Africa/Cairo

- Re-fetched PR #5 branch automation/milestone-7b-boolean-loop-return at head 0b8dee87b699eabcaaac37f111686231fb29a82c. It remains OPEN / UNMERGED, 2 commits ahead / 59 behind current default, with only three changed paths: Stage0/SharnouCompiler.ps1, Test.ps1, and Tests/Test-Stage7B.ps1. It is stale relative to current default and must not be merged or used as the next implementation base without an approved isolated branch.
- Latest PR #5 Windows run 44693097619: SUCCESS on the exact head. Stage 7A 23/23; Stage 7B 32/32 (15 positive runtime, 13 negative diagnostics, 4 instruction-presence checks); Combined result PASS. It did not run the 83-case baseline.
- Static review of Tests/Test-Stage7B.ps1 confirms that the short-circuit side-effect cases use literal left operands (false && ... and true || ...); there is no dynamic-variable-left case. The four machine checks only search for 0F84, 0F85, E9 and C3 byte patterns; they do not decode rel32 displacements or prove branch destinations.
- Static review of Stage0/SharnouCompiler.ps1 shows Get-ConstantValue at lines 322-326: when a Logical node's left value is unknown, it still calls Get-ConstantValue on the right subtree before returning unknown. This is a compile-time constant-arithmetic validation path, not evidence of runtime RHS evaluation. It can nevertheless reject a dynamic-left short-circuit expression whose unreachable RHS contains constant division by zero. Separate type/structural validation from constant-value evaluation so both operands remain type-checked while an RHS that runtime short-circuit skips is not evaluated by the constant evaluator.
- Existing tests do not explicitly prove Boolean function argument/return rejection while the Windows x64 function ABI remains integer-only. Add negative cases before any ABI extension.
- Next 7B proposal (not accepted, not implemented): add four dynamic-variable-left AND/OR skip/evaluate cases, two Boolean function ABI rejection cases, one three-level nested-loop target case, and strengthen the four machine checks with a bounded rel32 decoder that validates each target lies on an expected instruction boundary inside .text. Keep the existing 83 + 23 + 32 = 138 cases and add these seven cases for a 145-case same-commit Windows gate (20 positive, 15 negative, 4 instruction checks for the expanded 7B suite). The original 83-case files remain byte-for-byte frozen.
- No 7B source, tests, fixtures or PR were modified. No workflow was dispatched. Milestone 7B remains unaccepted; use a fresh isolated feature branch only after explicit scope approval and baseline/provenance prerequisites.

## Scheduled engineering session - 2026-11-27

### Live repository state

- Repository: Sharnou/Sharnou-Compiler.
- Default branch: Sharnou-Compiler; latest status-only HEAD after this session's plan and issue-register writes: db06b25f5d9e0a413552d9fe03b9d4fe3d98dfe0.
- Active DevAgent ACL recovery PR: #24, OPEN / DRAFT / UNMERGED, branch devagent-acl-transaction-recovery-20261126, head 21d00a80f51f3df7ebde4a16c18702d601402a25, base 8893ef5156b271132a4104300beb55cac5a74923. Mergeability metadata was null on the final read; the branch is stale relative to current default and must not be rebased or merged automatically.
- Other relevant candidates remain open: PR #18 Phase 2B.4 fixture/broker foundation; PR #17 baseline/ABI integration candidate; PR #5 old 7B candidate; PR #7 historical native test orchestrator. No PR was merged.

### Changes made

**Isolated PR #24 branch only**
- Commit 208c3d67398cfc6c823ca21b554e4c96f854da61: fixed the PowerShell diagnostic conversion of unsigned 0x80000000 so journal inspection no longer throws before reading the file.
- Commit 0ab5826d26fbe660ec7d8231b619b2e1549ea188: split journal signature/version rejection into distinct diagnostic stages.
- Commit b01b24acc71112919c02f1be3b286a1c32de1d4a: updated the bad-signature test to expect the more precise first-signature rejection code.
- Commit addc5b856bdb38bee1ae589b0d77d5f3e1592c2f: added a GetFileAttributesA path diagnostic after the native journal read-open failure.
- Commit 21d00a80f51f3df7ebde4a16c18702d601402a25: replaced the attribute probe with a native metadata-only CreateFile diagnostic to distinguish path resolution from data-read access.
- Changed paths: Stage0/SharnouCompiler.ps1; Tests/Test-DevAgentBroker.ps1.
- Current Git blob IDs: Stage0/SharnouCompiler.ps1 = 30fa431beb15809d82c035ef92041c98f7555b40; Tests/Test-DevAgentBroker.ps1 = a9631ac7550325fc0b07d91fd74c9dacb503c198.
- These are diagnostic/test changes only. They do not establish successful ACL recovery or enable model-facing execution.

**Default branch status-only documentation**
- Commit 0d72e58940d2fe295da4539eea2cf4f98a77ec48 updated Docs/AI-DEVELOPMENT-PLAN.md to record the user's explicit approval of 7B-7E and 8-13 plus the autonomous agent/research scope. This is scope approval only, not implementation acceptance or PR approval.
- Commit db06b25f5d9e0a413552d9fe03b9d4fe3d98dfe0 appended the live findings to Docs/AI-ISSUE-REGISTER.md.
- No compiler source, verifier, tests, fixtures, workflow, runtime, Engine, IDE or game source was changed on the default branch.

### Windows CI evidence

- [45963617323](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45963617323): WINDOWS CI PASS, frozen M1-M6 baseline 83/83 on PR #24 head 21d00a80f51f3df7ebde4a16c18702d601402a25. Counts: Stage 2 25/25; Stage 4 20/20; PE verifier 4/4; Stage 5 25/25; Stage 6 9/9.
- [45963690266](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45963690266): WINDOWS CI PASS, default Stage 7A 23/23 on documentation-only commit 0d72e58940d2fe295da4539eea2cf4f98a77ec48.
- [45963617259](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45963617259): candidate Stage 7A/broker workflow was IN_PROGRESS at the latest live check. It is NOT classified as pass, failure, or complete. Re-check its final job log in the next run.
- [45963052813](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45963052813): WINDOWS CI FAILURE on earlier candidate head addc5b856bdb38bee1ae589b0d77d5f3e1592c2f. Three malformed-journal negative cases passed. The forced-crash recovery failed: native CreateFileA and subsequent GetFileAttributesA path probe returned Win32 ERROR_ACCESS_DENIED (5); broker status -2405; exact pre-run DACL/mandatory-label restoration did not occur. The PowerShell probe could open/read the journal and its header was valid (magic SHARACL1, version 1, descriptor lengths 188 bytes each; journal SHA-256 18DD6A5DF9CB30707110CF66D8A23DAA884EE3691842E7B2E8CA491946ED2FEC).
- [45962694782](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45962694782): candidate failure because the bad-signature diagnostic was refined from generic -405 to -450 before its test expectation was updated.
- [45962179131](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45962179131): candidate failure due the same diagnostic expectation mismatch; the three malformed-journal cases were not yet all validated under the refined stage code.
- [45961851035](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45961851035): candidate failure because the diagnostic script threw on Convert.ToUInt32("-2147483648") before it could print the journal contents.

### Evidence classification

- WINDOWS CI PASS: frozen M1-M6 83/83 on candidate head 21d00a80f51f3df7ebde4a16c18702d601402a25; default Stage 7A 23/23 on 0d72e58940d2fe295da4539eea2cf4f98a77ec48.
- WINDOWS CI FAILURE: crash-safe ACL recovery on earlier candidate head addc5b856bdb38bee1ae589b0d77d5f3e1592c2f; exact rollback is not proven.
- IN PROGRESS / NOT RUN: candidate run 45963617259 final result.
- REPOSITORY PRESENT / STATIC REVIEWED: compiler emitter, journal format, broker test harness, current PR #24.
- NOT IMPLEMENTED / NOT RUN: Sharnou-compiled autonomous AI source-generating agent, provider adapters, persistent worker deployment, restart/checkpoint proof, and end-to-end issue-to-PR autonomy.
- BLOCKED: production broker crash recovery; clean explicit environment (prior Phase 2B.4 fixture error 203); full handle/output isolation; native self-hosted compiler and persistent host; live OpenAI/Perplexity credentials.
- User-approved scope: 7B-7E and Engine/Honour War 8-13 plus the autonomous agent and research escalation. PR #5 remains a stale candidate implementation, not accepted code. No 7B-7E implementation was performed in this session.

### Next dependency-ordered task

Retrieve the final result of run 45963617259. Decode whether the native metadata-only journal open succeeds. If it succeeds, isolate the generic-read/access check; if it fails, inspect the constructed path buffer and broker process token/ACL context. Reproduce and fix the native failure without weakening the ACL policy. Then rerun the complete crash-recovery adversarial suite and prove exact DACL/mandatory-label rollback and journal retirement. Keep PR #24 draft/unmerged and model-facing process execution disabled. After the security boundary is proven, return to the accepted compiler sequence: baseline provenance/ABI, 7B-7E, native runtime and SharnouDevAgent, then Engine 8-13 and Honour War integration.

## Follow-up native-path diagnostic - 2026-11-27

After the prior session record, one more isolated diagnostic commit was added to PR #24:

- Branch: devagent-acl-transaction-recovery-20261126.
- Commit: bd411c2fc777006f9b1160ab8d3d5992c2a15afa.
- Changed path: Stage0/SharnouCompiler.ps1.
- The recovery emitter now writes the exact constructed journal path to redirected stdout when the GENERIC_READ open fails, using existing GetStdHandle and WriteFile imports. No new PE imports were added. It then performs the metadata-only CreateFile probe. This is diagnostic-only and must be removed or gated before production acceptance.
- M1-M6 baseline run [45964360562](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45964360562): WINDOWS CI PASS 83/83 on exact candidate head bd411c2fc777006f9b1160ab8d3d5992c2a15afa.
- Candidate Stage 7A/broker run [45964360481](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45964360481): IN PROGRESS at the latest check; no conclusion claimed.
- Next check: retrieve its final log and inspect the ACL_RECOVERY_NATIVE_PATH line. This will establish the exact native path string before further changes to ACL or access policy.

### Cross-repository live inventory

- Sharnou-IDE: default main HEAD ae596680806e7534feddd0889150874fb32fee49; open PR #3 production roadmap and PR #1 compiler resolver; latest policy run 44594245147 SUCCESS.
- Sharnou-Engine: default main HEAD 91f90cf34c081184d54e5d3f71435922679ff5f8; open PR #2 production roadmap and PR #1 compiler C++ target fail-closed gate; latest policy run 44594247991 SUCCESS.
- Honour-War: default main HEAD 6608c5607e187f05b39b198eeb595c2e89af595b; open PR #15 compiler pin; latest stack validation run 44178026612 SUCCESS.
- No IDE, Engine, or Honour War files were changed in this session. These policy/roadmap runs are not proof of a native IDE/Engine/game executable or gameplay runtime.


## Scheduled compiler and DevAgent qualification - 2026-11-28 08:47 Africa/Cairo

### Live default-branch and compiler audit

- Default branch HEAD at the start of this run: `53e26cca3c4b55865ca595801e09c0d62e61975f`.
- Compared with the last code-tested default commit `6899a086bb9b212a7a1e714d1e8fba375ae28fb6`, the default branch is 15 commits ahead / 0 behind. The complete comparison contains only `Docs/AI-DEVELOPMENT-PLAN.md`, `Docs/AI-ISSUE-REGISTER.md`, and `Docs/AI-SESSION-STATE.md`; no compiler, verifier, test, workflow, fixture, runtime, Engine, IDE, or game source changed in that interval.
- Default Stage 7A run [45638680338](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/45638680338) completed SUCCESS on code commit `6899a086bb9b212a7a1e714d1e8fba375ae28fb6`: 23/23 (8 positive runtime, 12 negative diagnostics, 3 instruction checks). The current default compiler/test code is unchanged from that tested commit; the later commits are documentation-only. The frozen 83-case suite is still not integrated into default.
- PR #6 remains OPEN / UNMERGED at `9dfe1bc09685a6f7deb9d29b5192b1aae0686039`, 15 ahead / 67 behind default. Exact-head Windows run [44700641397](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44700641397) completed SUCCESS (83/83); [44700641419](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44700641419) completed SUCCESS (Stage 7A 23/23). This is same-head CI evidence for the frozen baseline and Stage 7A, not default-branch integration. Do not merge PR #6 automatically.
- PR #5 remains OPEN / UNMERGED at `0b8dee87b699eabcaaac37f111686231fb29a82c`; its historical run [44693097619](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44693097619) passed Stage 7A 23/23 and Stage 7B 32/32, but did not include the 83-case baseline. The candidate remains stale and its previously recorded dynamic-left short-circuit constant-evaluation gap and opcode-only branch checks remain unresolved. 7B scope is user-approved in section 12 of the plan, but this candidate is not accepted implementation.

### Phase 2B.8 R5.1 exact-head Windows qualification

- PR #32 remains OPEN / DRAFT and is the SCM-host design/preflight only; it does not emit or install a service.
- PR #33 R5.1.a remains OPEN / DRAFT at `2583faec76d5e469962756d17d2ffabecd6fcd98`. Exact-head Windows Server 2025 run [46066382172](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46066382172) completed SUCCESS: focused PE relocation suite 21/21; Stage 7A 24/24; frozen M1-M6 baseline 83/83; combined result PASS. Artifact 15231785189, SHA-256 `698ebd55dfb66b529cd8b001aa986e4832e995e8f37a68f7906c7db19546b725`.
- PR #35 R5.1.b remains OPEN / DRAFT at `ab00219f1aa9783c148035b754eebce7269f6fbb`, stacked on PR #33. Exact-head Windows Server 2025 run [46070065850](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46070065850) completed SUCCESS; focused typed callback-pointer/Win64 ABI probe PASS; Stage 7A 24/24; frozen M1-M6 83/83; combined result PASS; exact-head acceptance manifest PASS. Artifact 15232513039, SHA-256 `b246b9e588d06c956ce59ea6583b7da99f1d9a02f3e35df50e8a5fc9a99ed10f`. Windows log source hashes: Stage0 compiler `ae0af9ead1b06a367b61ece04e6f66da0426a9d7d6787f8eaf5dc91c0b5e1015`; PE verifier `9ee2eaa09f27fdf71df72a3dd6213ab011817221e352101971dc85924879cd27`. The focused callback test does not print a numeric case total; no count is inferred.
- The R5.1.b exact-head manifest explicitly reports `native_scm_service_implemented=false`. The generated callback probe is not an SCM service. The test-only intrinsic `sh_win64_callback_abi_probe` remains behind `-EnableWin64CallbackTests` and is absent from the default compiler builtin catalog; it is not a production source-level callback facility.
- Both R5.1.a and R5.1.b qualify only their bounded relocation/callback primitives on draft feature branches. They are not default-branch integration, service-host implementation, or Phase 2B.8 security acceptance.

### Dependency and unresolved evidence

- PR #36 is OPEN / DRAFT and documentation-only for R5.2/R5.3; head `61ab29abec4286dc1a92c3b2f6cdea60f6340e53`, based on the R5.1.b branch. Its contract correctly retains R5.1.c (real Sharnou-generated inert SCM service host) and R5.1.d (actual SCM startup/stop/shutdown/failure/cleanup qualification) as mandatory prerequisites. Do not begin R5.2 implementation before both pass; R5.3 follows accepted R5.2.
- The R5.1.a/b combined transcripts still mark the Low-IL AppContainer DPAPI protection subtest INCONCLUSIVE because Windows PowerShell could not load `System.Security` (FileNotFoundException). It is not a pass and remains a Phase 2B.8 evidence gap.
- R5.1.c must compile a genuine service executable from Sharnou source, verify the actual PE import table and exception/relocation directories, and exercise a disposable SCM service. It must remain inert: no pipe listener, key provisioning, journal, profile mutation, or child execution. R5.1.d must independently qualify real SCM state transitions, STOP/SHUTDOWN/INTERROGATE, failure injection, repeated stop/start, process exit, handle cleanup, and forced termination.
- Model-facing process execution and autonomous execution remain DISABLED. No Sharnou-generated SCM service or complete autonomous SharnouDevAgent executable was produced in this run. No source changes, PR changes, merges, or workflow dispatches were made.

### Evidence classification and next bounded task

- WINDOWS CI PASS: 45638680338 (default Stage 7A 23/23); 44700641397 (PR #6 baseline 83/83); 44700641419 (PR #6 Stage 7A 23/23); 46066382172 (R5.1.a relocation 21/21, Stage 7A 24/24, baseline 83/83); 46070065850 (R5.1.b callback ABI PASS, Stage 7A 24/24, baseline 83/83).
- REPOSITORY PRESENT / STATIC REVIEWED: current default roadmap/status files, PR #32 SCM-host specification, PR #33 relocation implementation, PR #35 callback ABI implementation/test, and PR #36 R5.2/R5.3 design.
- NOT RUN: R5.1.c service image, R5.1.d real SCM lifecycle qualification, independent DPAPI fix, R5.2 key provisioning, R5.3 pipe implementation, R25-R4 archive comparison, and expanded same-head 145-case 7B gate.
- BLOCKED: R5.1.c/.d are not implemented; Low-IL DPAPI subtest is inconclusive; 83-case baseline remains absent from default; PR #6 is stale/diverged; full 7B gate is not yet present on one exact head.
- Next bounded task: implement R5.1.c on a fresh isolated branch stacked on the qualified R5.1.b head, using the Sharnou compiler to generate the inert SCM service image. Keep R5.1.d as the following separate qualification increment and keep PR #36 design-only until both gates pass.


## DGA-GFX-0.1 - DevAgent automatic graphics campaign contract - 2026-11-28

- **Request:** user explicitly wants SharnouDevAgent to automatically generate, test, repair and submit the complete GFX-0.1..GFX-0.8 and GFX-A.1..GFX-A.3 program.
- **Default baseline reviewed:** Sharnou-Compiler, HEAD 36b07383cb0ee1996298724202454eb8aec57d98.
- **Branch:** devagent-gfx-campaign-automation-20261128.
- **Contract files:** Projects/DevAgent/GfxCampaign.v1.json, Schemas/DevAgent/GfxCampaign.v1.schema.json, Docs/DEVAGENT-GFX-MILESTONE-AUTOMATION.md; README links were updated.
- **Campaign content:** all eleven requested milestones, explicit dependency DAG, allowed path sets, specialist roles, deliverables, acceptance gates, hard stops, exact-head Windows/physical-GPU evidence requirements, owner decisions and draft-PR-only execution policy.
- **Current GFX evidence:** PR #39 is draft architecture only; PR #41 is draft SGIR/1 code candidate and exact-head Windows PowerShell 5.1 qualification is not verified. The campaign does not mark either accepted or duplicate their work.
- **Current DevAgent reality:** no production local in-process inference, typed source patch/rollback engine, durable restart-safe worker, accepted model-facing process broker, or native GitHub/Actions evidence adapter is present on default. PR #7 must not be reused as a model command runner. Phase 2B.8/R5.1.d remains an independent security gate.
- **Activation:** BLOCKED until the DevAgent prerequisites are built and qualified. No autonomous source generation, process execution, default-branch write, merge or release occurred in this increment.
- **Qualification status:** repository files were created and structurally reviewed; Windows PowerShell execution was not run by this environment. The schema/manifest JSON and dependency DAG still require the planned deterministic validator DGA-0.2.
- **Next DevAgent sequence:** DGA-0.2 manifest validator/dependency planner; DGA-0.3 durable task journal/restart recovery; DGA-0.4 native read-only repository/Actions adapter; DGA-0.5 real local model inference; DGA-0.6 typed patch transaction engine; DGA-0.7 accepted process broker/security gates; DGA-0.8 specialist orchestration/review/repair/evidence; DGA-0.9 campaign runner and draft-PR lifecycle.


### DGA-GFX-0.1 pull-request and static reconciliation update - 2026-11-28

- Draft PR: [#42 - DGA-GFX-0.1: define automatic Sharnou graphics milestone campaign](https://github.com/Sharnou/Sharnou-Compiler/pull/42).
- Live PR head: use PR #42 metadata as the source of truth; its head advances with status-only commits and must not be copied from a stale session snapshot.
- Base: default branch HEAD 36b07383cb0ee1996298724202454eb8aec57d98.
- Changed paths: seven (campaign manifest, campaign schema, automation design, README, master plan, session state and issue register).
- Static reconciliation: schema and manifest both parse as JSON; manifest contains exactly 11 milestone IDs; all dependency references resolve; custom DAG cycle check found no cycle; schema-required/top-level and milestone property sets have no extra or missing fields.
- PR #39 is confirmed OPEN/DRAFT/UNMERGED at architecture head da35987afb7db46736b152bc6c249634a886e836. PR #41 is confirmed OPEN/DRAFT/UNMERGED at SGIR candidate head d331970ab3fd463e3977aaba04fccd12bd523dad.
- No full JSON Schema engine validation, PowerShell execution, Windows CI execution or GPU runtime test was performed in this environment. PR #42 is a contract/documentation PR, not a native DevAgent implementation.
- Clarification: design-only acceptance is a document/schema gate; it is never labelled Windows runtime PASS. Code-bearing milestones need exact-head Windows evidence where required, and physical-GPU milestones additionally need real adapter captures.


### DGA-GFX-0.2 implementation candidate - 2026-11-28

- Isolated implementation branch: devagent-gfx-campaign-planner-20261128, stacked on the DGA-GFX-0.1 campaign branch devagent-gfx-campaign-automation-20261128.
- Source implementation commit: debf4f18b6459bec9e8b150a7596754fc2ed2208.
- Added the PowerShell campaign validator/planner, offline CLI, contract tests, a versioned read-only PR snapshot schema, and a Windows PowerShell 5.1 GitHub Actions workflow.
- Added sourceBaseBranch to the two existing PR records. PR #39 targets Sharnou-Compiler; PR #41 intentionally stacks on graphics-compiler-gfx01-architecture-20261128. The planner must preserve this branch topology and not incorrectly require every PR to target default.
- Added continuousImprovement to the campaign data model. GFX-0.8 is not the end of graphics compiler development. The policy calls for ongoing primary-source research, source/revision/content-hash provenance, measured baselines, versioned follow-on milestones, independent review and owner acceptance.
- Planner states and exact-head evidence are not trusted from manifest status alone. Existing PRs need a live snapshot, matching base/head/head SHA, required exact-head Windows artifact, physical-GPU capture where applicable, and explicit owner acceptance.
- Static pre-commit checks verified exactly eleven milestone IDs, all dependency references resolve, the graph is acyclic, expected deterministic order is stable, and the six implementation/data files are ASCII-only.
- Windows PowerShell 5.1 execution is NOT YET VERIFIED. The dedicated workflow is being added in the follow-up commit; no DGA-0.2 test pass is claimed until the exact branch head succeeds.
- Current DevAgent activation remains BLOCKED. The planner does not generate source or run any command. Local inference, patch transactions, durable journal, accepted process broker, GitHub/research adapter, model-facing process execution and autonomous writes remain disabled.
- Next task after DGA-0.2 qualification: DGA-0.3 append-only journal, hash-bound checkpoints, crash recovery and idempotent reconciliation. Do not bypass the separate Phase 2B.8/R5 native security gates.


### DGA-GFX-0.2 qualification - 2026-11-28

- Exact PR head qualified: 6299da2234d4adcb1a3c01efd70225580d230761.
- Windows PowerShell 5.1 pull-request run #46148617044: PASS.
- Windows PowerShell 5.1 branch-push run #46148612214: PASS.
- DGA-0.2 tests: 47 passed, 0 failed, 47 total. ASCII/BOM policy passed. Planner CLI completed successfully and reported the expected BLOCKED states.
- PR #43 remains a draft stacked on PR #42. No default-branch merge occurred.
- Qualification applies only to campaign validation/readiness planning. It does not turn on model inference, research, automatic code generation, child-process execution, or GFX rendering.


### DGA-GFX-0.3 implementation candidate - 2026-11-28

- New isolated branch: devagent-gfx-task-journal-20261128, based on qualified DGA-GFX-0.2 PR #43 head 9db82798bd3e4f97f16cbfa74baee85687932ce1.
- Added Tools/DevAgent/GfxTaskJournal.psm1: immutable one-record-per-file event journal, SHA-256 hash chain, per-directory writer mutex, temporary-file flush/rename, deterministic task identities, idempotency conflict detection, state-transition replay, immutable checkpoint files and checkpoint hash chains.
- Added bounded task lifecycle operations: plan, start, checkpoint, restart interruption/recovery, resume, complete, fail and cancel.
- Added Tools/DevAgent/Invoke-GfxTaskJournal.ps1 for Initialize/Inspect/Recover; it has no process or network capability.
- Added journal/checkpoint envelope schemas, Windows PowerShell 5.1 test suite and dedicated GitHub Actions workflow.
- Recovery policy: in-flight RUNNING tasks are marked INTERRUPTED exactly once; resumption must bind to the latest hash-verified checkpoint. Duplicate requests with identical keys/content are no-ops; conflicting reuse is rejected.
- Checkpoint state is bounded to 256 KiB, credential-shaped property names are rejected, and only fixed-schema event metadata enters the journal. Do not store tokens, secrets, prompts, proprietary source or raw research.
- No DGA-0.3 Windows test pass is claimed yet. Exact-head CI is required.
- No background research, local model inference, source generation, process execution, GitHub mutation, automatic PR/merge/release or GFX runtime work is enabled. Campaign activation remains blocked.
- Known boundary: SHA-256 chaining detects corruption but does not authenticate against an attacker able to rewrite the complete journal. Service-owned ACL protection and the separate Phase 2B.8/R5 security gates remain mandatory before model-controlled execution.


### DGA-GFX-0.3 qualification completed - 2026-11-28

- Final code/test head qualified: 847e9e7c3c5b07d02ce2cb21aa56caac1293e4fa.
- Draft PR #44: https://github.com/Sharnou/Sharnou-Compiler/pull/44 (base: devagent-gfx-campaign-planner-20261128; parent DGA-GFX-0.2 PR #43).
- Windows PowerShell 5.1 push workflow #46159857700: PASS.
- Windows PowerShell 5.1 PR workflow #46159863463: PASS.
- DGA-GFX-0.3 suite: 30 passed, 0 failed. ASCII/BOM gate and CLI Initialize/Inspect passed.
- Additional hardening tests prove relative and UNC journal roots are rejected, resume is refused without a committed checkpoint, two checkpoint generations form a verified predecessor chain, missing interior records fail closed, and modified record/checkpoint bodies are rejected.
- No default branch merge. No local inference, process execution, background research, autonomous source generation, or GitHub mutation has been activated by this persistence increment.
- Known limitation: the named mutex is in the Local namespace and coordinates within one Windows logon session only. Cross-session same-root writer coordination is not supported.
- Integrity is not authentication: SHA-256 chaining cannot prevent a principal with write access from rebuilding the entire journal with fresh hashes. Service-owned ACLs and the separate Phase 2B.8/R5 trust boundary are still required.


### DGA-GFX-0.4 implementation candidate - 2026-11-28

- Branch: devagent-gfx-readonly-github-adapter-20261128; starting commit: dba4e402f49162c3bd4b71ad0f1b0e90cf144c0e.
- Implemented Tools/DevAgent/GfxGitHubAdapter.psm1, Tools/DevAgent/Invoke-GfxGitHubAdapter.ps1, Schemas/DevAgent/GfxGitHubEvidence.v1.schema.json, Tests/Test-GfxGitHubAdapter.ps1 and .github/workflows/devagent-gfx-github-adapter.yml.
- Adapter scope is read-only and fixed to Sharnou/Sharnou-Compiler. It uses typed repository/branch/commit/file/PR/Actions/artifact endpoints and GET-only HTTPS transport.
- Source reads resolve refs to commit SHA, validate Git blob SHA-1 and record SHA-256 and byte count. Actions runs must match the requested exact commit; artifact records bind to run IDs and GitHub-reported artifact digests.
- Token setup is interactive SecureString and stores a current-user DPAPI-protected value with an owner-only ACL. No token argument or secret echo is exposed.
- Exact-head Windows PowerShell 5.1 qualification is pending. The API-reported artifact digest is metadata only until a separate download-and-rehash implementation exists.
- No PR merge, base-branch write, process execution, model inference, code generation or background automation is enabled.


### DGA-GFX-0.4 qualification - 2026-11-28

- Feature code/test head: bacde01986c701ca8735e0e27591bdba3f3b2235.
- Draft PR #45: https://github.com/Sharnou/Sharnou-Compiler/pull/45, based on draft PR #44 branch devagent-gfx-task-journal-20261128.
- Windows PowerShell 5.1 push run #46164326875: PASS.
- Windows PowerShell 5.1 pull-request run #46164332876: PASS.
- DGA-GFX-0.4 suite: 44/44 passed; DGA-GFX-0.3 journal suite: 30/30 passed. Schema, ASCII/no-BOM and credential-status checks also passed.
- Evidence checkpoints are bounded metadata-only snapshots in a distinct DGA-GFX journal. No raw source file content, token or model conversation is persisted.
- The GitHub artifact digest is not an independently verified archive digest because this milestone does not download artifact ZIP bytes.
- Current-user DPAPI and local owner ACL are not equivalent to service-owned R5 credentials. No worker, inference, process execution, autonomous source generation, GitHub mutation or background scheduler has been enabled.
- The workflow reruns on every tracked docs/source change. Treat the complete PR tip as qualified only when both push and PR Windows PowerShell 5.1 jobs pass; PR #45 description/checks contain the authoritative final SHA and run IDs. Verified totals: 44 adapter tests and 30 journal regression tests passed.


### DGA-GFX-0.4 final exact-head qualification after collection edge-case repair - 2026-11-28

- Draft PR #45 remains open and stacked on DGA-GFX-0.3 PR #44. No merge or default-branch update occurred.
- A post-implementation review found a Windows PowerShell pipeline edge case: a root JSON array returned by the shared API JSON function could be enumerated into zero or one pipeline outputs. That made the PR collection reader reject an empty response or a one-item response even though multi-item responses worked.
- Fixed the JSON return boundary to preserve the parsed root value as one pipeline object. Added regression tests for empty PR collections, exactly one PR, two-page collection ordering and short-page termination.
- Final source/test head after this repair: 27257e828cee3cea5a7ae76414d02f9b9ce975a5.
- Windows PowerShell 5.1 push run #46165497856: PASS. Pull-request run #46165500947: PASS.
- Exact-head DGA-GFX-0.4 tests: 49 passed, 0 failed. Inherited DGA-GFX-0.3 task-journal tests: 30 passed, 0 failed. Strict evidence-schema, ASCII/no-BOM and credential-status CLI checks passed.
- Scope remains read-only: fixed-repository metadata/branch/commit/source/PR/Actions/artifact-metadata GETs; exact commit pinning; Git blob SHA-1 verification plus SHA-256; bounded metadata-only journal checkpoints.
- Qualification is not full live-service acceptance: mocked HTTP transport was used by adapter tests; no live credential/API round-trip or artifact archive download/hash was performed. GitHub artifact digest remains API-reported metadata, not independently verified payload evidence.
- Credential protection remains CurrentUser DPAPI with a local owner-only ACL, not a service-SID broker. DGA task-journal hash chaining is not authentication. Phase 2B.8/R5 service identity, key and ACL gates remain separate prerequisites.
- No process execution, inference, source generation, research daemon, worker, GitHub mutation, workflow dispatch/rerun, merge or release was enabled.
- Next DevAgent increment: DGA-GFX-0.5, genuine Sharnou-owned in-process local inference runtime design/implementation, with no child-process fallback and no authority to write the repository or launch arbitrary commands.- The final documentation sync tip is subject to the same branch-push and pull-request Windows workflow; only those results at the resulting exact SHA are the final PR-head qualification anchor.


## DGA-GFX-0.5A - local inference model contract - 2026-11-28

- **Starting repository state:** DGA-GFX-0.4 draft PR #45 exact head `485481364d57153b16e340d7333a9bf6f4a94e0c`, stacked on DGA-GFX-0.3 PR #44. New isolated branch: `devagent-gfx-local-inference-contract-20261128`.
- **Scope implemented in this slice:** versioned strict model profile schema, candidate model metadata, fail-closed profile/readiness validator, CLI and Windows PowerShell 5.1 qualification workflow. This is DGA-GFX-0.5A, not the complete DGA-GFX-0.5 runtime.
- **Initial reference model:** HuggingFaceTB/SmolLM2-135M-Instruct, config revision `02e84e7cc564d9c3ca090f978a4da4698ccaac29`. The candidate profile records the declared Apache-2.0 model-card license and BF16 Llama architecture as reference metadata. Only the configuration revision is pinned; weight, tokenizer and chat-template artifacts remain explicitly UNPINNED/UNVERIFIED. No model artifact was downloaded or hashed.
- **New paths:** `Docs/DGA-GFX-0.5-LOCAL-INFERENCE.md`; `Schemas/DevAgent/GfxLocalModel.v1.schema.json`; `Projects/DevAgent/Models/SmolLM2-135M-Instruct.profile.v1.json`; `Tools/DevAgent/GfxLocalInferenceContract.psm1`; `Tools/DevAgent/Invoke-GfxLocalInferenceContract.ps1`; `Tests/Test-GfxLocalInferenceContract.ps1`; `.github/workflows/devagent-gfx-local-inference-contract.yml`.
- **Policy:** in-process Sharnou CPU runtime only; networking off during inference; no process launch, shell, dynamic library, repository write, model-issued tool calls, external inference runtime, or policy/acceptance authority. The validator returns `BLOCKED` while artifacts, license file, golden vectors and native runtime evidence are missing.
- **Critical compiler prerequisite:** the current documented Sharnou language/ABI does not yet establish all FP32 arithmetic, BF16 conversion, tensor-memory and floating-point Windows x64 ABI rules needed by this BF16/FP32 model. These must be specified and qualified before tensor/transformer kernels are generated; no external compiler or numerical runtime may be used to bypass them.
- **Execution evidence:** repository content was created through Git object operations. Windows PowerShell 5.1 tests, YAML/workflow execution, tokenizer vectors, tensor kernels and native inference are **NOT RUN** at this point. CI is required on the resulting exact PR head. No SharnouDevAgent executable or model inference was built or run.
- **Activation:** campaign remains BLOCKED. DGA-GFX-0.5 is not complete; only its 0.5A contract/readiness slice is proposed for review. DGA-GFX-0.6+ and model-facing process execution remain gated by their own dependencies and Phase 2B.8/R5.
- **Next bounded action:** qualify the 0.5A contract on Windows, then reconcile the compiler's floating-point/array/pointer/heap/ABI prerequisites and pin actual model/tokenizer/license artifacts before implementing the safe model-container reader.

### DGA-GFX-0.5A draft PR opened - 2026-11-28

- Draft PR: [#46 - DGA-GFX-0.5A: define native local-inference model contract](https://github.com/Sharnou/Sharnou-Compiler/pull/46), stacked on DGA-GFX-0.4 PR #45. It remains OPEN / DRAFT / UNMERGED.
- Initial code-bearing commit: `f445706d604381b0b116b907b3ce8f63264338f5`. A static review then corrected the profile-reader return to use an explicit variable for PowerShell 5.1 compatibility; updated source/test head: `123264b133f6147520084ddccab7801617cf9510`.
- Changed paths total: 10 (seven new contract/profile/test/workflow files plus the session-state, issue-register and README updates).
- Windows Actions run `46170545017` started on the corrected source/test head; its status at this documentation update is **IN PROGRESS**, so no Windows test result is claimed. A later documentation synchronization will require its own exact-head run.
- The earlier run on pre-correction head `f445706d604381b0b116b907b3ce8f63264338f5` is not qualification evidence for the updated branch tip.
- The branch remains based on PR #45's exact head and no default-branch changes or merges were performed.


### DGA-GFX-0.5A Windows qualification update - 2026-11-28

- Corrected code/test head `123264b133f6147520084ddccab7801617cf9510`: PR run [46170550007](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46170550007) and push run [46170545017](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46170545017) both completed SUCCESS.
- Documentation-synchronized head `a0f4fcdb78e2e68a3830e6fc6bb32942e64a42fd`: PR run [46170595343](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46170595343) and push run [46170590806](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46170590806) both completed SUCCESS.
- Exact a0f4 head Windows PowerShell 5.1 results: DGA-GFX-0.5A contract 30/30; inherited DGA-GFX-0.3 journal 30/30; inherited DGA-GFX-0.4 adapter 49/49. Total 109 passed, 0 failed across these three suites. ASCII/no-BOM, strict profile checks, CLI, and explicit readiness=BLOCKED checks passed.
- This qualifies the contract/readiness slice only. It does not qualify model parsing, tokenizer, numeric kernels, transformer inference, offline generation, or a native DevAgent executable.
- The final state/README synchronization in this commit will trigger another exact-tip Windows run; results must be inspected before the new PR tip is treated as qualified.


## DGA-GFX-0.5B - bounded Safetensors inspection - 2026-11-28

- Parent is DGA-GFX-0.5A draft PR #46 exact head `82bf0409ad2d32c4079b28f221838da24b0795b2`. New isolated branch: `devagent-gfx-safetensors-reader-20261128`; this is stacked on #46 and does not modify the default branch.
- Added a PowerShell 5.1 bounded Safetensors v1 header inspector, strict duplicate-key JSON scanner, BF16 tensor metadata/shape/offset validator, exact local artifact SHA-256 verifier, candidate artifact-lock schema/manifest, inspection CLIs, adversarial fixtures, Windows workflow and this milestone record.
- Upstream Hugging Face Xet pointer for pinned model revision `02e84e7cc564d9c3ca090f978a4da4698ccaac29` reports `model.safetensors` size 269060552 bytes and SHA-256 `5af571cbf074e6d21a03528d2330792e532ca608f24ac70a143f6b369968ab8c`. This is upstream pointer evidence only; local independent hashing and actual header inspection have NOT been run.
- `tokenizer.json` and `tokenizer_config.json` are revision-pinned but byte counts/SHA-256 remain pending. The model card declares Apache-2.0, but an independently pinned license text file is not established. Lock explicitly keeps these qualification states false.
- Important boundary: the implemented parser is a PowerShell qualification oracle, not the native Sharnou model reader. It reads only the 8-byte prefix and bounded JSON header; never reads tensor payload, maps data, or executes serialized content. No weights were downloaded.
- Windows tests and CI are NOT RUN until the exact PR head. No actual model file was inspected. DGA-GFX-0.5B remains a partial candidate; artifact qualification and native reader remain blocked. Native port depends on verified Sharnou checked integer, byte-buffer, file I/O and memory-ownership semantics. DGA-GFX-0.5C tokenizer and all inference remain gated.
- Security remains unchanged: no network/process/shell/dynamic-library/repository-write/model tool authority. Phase 2B.8/R5 is independent.


### DGA-GFX-0.5B candidate Windows qualification - 2026-11-28

- Code/test head `673839fe71fb7aff7afda9a96957431261c732df` passed both push workflow [46172747892](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46172747892) and PR workflow [46172753275](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46172753275) on exact head.
- Windows PowerShell 5.1 results: Safetensors adversarial suite 26/26; DGA-GFX-0.5A contract 30/30; DGA-GFX-0.3 journal 30/30; DGA-GFX-0.4 adapter 49/49. Total 135 passed, 0 failed.
- The 26 fixtures cover valid BF16 metadata, string-only metadata, duplicate JSON keys, unsupported dtype, shape/byte mismatch, negative/zero dimensions, rank cap, element-count overflow, element alignment, out-of-range offsets, trailing bytes, gaps, overlap, non-string metadata, unknown tensor fields, malformed/non-object headers, truncation, file/header caps, local SHA-256 match/mismatch and byte-count mismatch.
- This evidence qualifies only the PowerShell header-inspection and artifact-lock preflight slice. The actual 269060552-byte model file was not downloaded, locally hashed or parsed. Its published Xet pointer digest remains upstream evidence only.
- Tokenizer/tokenizer-config SHA-256 values remain pending; license remains model-card declaration only; native Sharnou reader and native inference are not implemented. Readiness remains BLOCKED.
- A documentation synchronization commit follows; it creates a new exact PR head and requires another Windows run before the updated PR tip is considered qualified.


## DGA-GFX-0.5G final workflow qualification and next action - 2026-11-29 Africa/Cairo

- Current candidate: PR #52, DGA-GFX-0.5G Sharnou-owned web search and LLM context. PR #52 is OPEN / DRAFT / UNMERGED, base branch devagent-gfx-artifact-qualification-20261128, head branch devagent-gfx-owned-web-search-20261129. This is still a stacked candidate, not part of the default branch.
- Final candidate head: 6ea625300f0cae13004a513829904e2314d87d45.
- Workflow correction: the 0.5G workflow pull-request base filter previously named the old 0.5F branch. It now names the actual stacked base devagent-gfx-artifact-qualification-20261128, so the PR workflow executes after the PR base was retargeted. Only .github/workflows/devagent-gfx-owned-web-search.yml changed in this final correction.
- Exact-head Windows CI: push run [46196529414](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46196529414) and pull-request run [46196533615](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46196533615) both completed SUCCESS on the exact final head.
- Test results: owned web search 20/20; 0.5F Hub provenance 12/12; 0.5E artifact qualification 11/11; 0.5D tokenizer pipeline 11/11; 0.5C BPE 9/9; 0.5B Safetensors 26/26; 0.5A contract 30/30; 0.3 journal 30/30; 0.4 GitHub adapter 49/49. Combined 198 passed, 0 failed. Artifact lock/model readiness checks stayed BLOCKED.
- Independence: the candidate removes the Brave Search API adapter and uses Sharnou-owned crawler, local corpus, lexical tokenizer, BM25 ranking and source-addressed context. No third-party search API, tokenizer runtime, hosted LLM, or external inference engine is required. No live crawler test was run; the new 20-case suite uses synthetic fixtures.
- Security limitation: the current Windows PowerShell HttpWebRequest transport does not bind the DNS address checked by preflight to the actual TCP socket. DNS rebinding is therefore not fully eliminated. Arbitrary-domain unattended crawling remains prohibited.
- Next action tracked: issue [#53 - DGA-GFX-0.5H: IP-pinned HTTPS transport and native Windows network ABI qualification](https://github.com/Sharnou/Sharnou-Compiler/issues/53). H.1 must first define/qualify the manifest-backed typed Win64 import and ABI contract. H.2 may then implement direct pinned-IP Winsock plus Schannel TLS; H.3 must prove peer-IP binding, SNI/hostname/chain validation, strict HTTP framing and failure handling. The current Stage0 compiler API imports are implemented as a compiler-owned builtin/intrinsic table and manually emitted IAT calls; a reusable typed FFI contract was not established by the reviewed source. Do not pretend H.2 can be implemented safely before H.1 and the compiler ABI prerequisites are addressed.
- No H implementation: this session created the issue specification only; no Winsock/Schannel transport, general FFI, native compiler code, inference runtime, or model activation was implemented. No native Sharnou executable was generated or run.
- Other integration boundary: PR #50 and earlier DGA-GFX stacked PRs remain open/draft/unmerged. PR #51 is closed as superseded by #52. Do not merge #52 independently of its base chain or claim these GFX changes are on default.

### Evidence classification

- DGA-GFX-0.5G final candidate: WINDOWS CI PASS on exact final head 6ea625300f0cae13004a513829904e2314d87d45.
- Native pinned transport: NOT IMPLEMENTED / NOT RUN.
- Real public-web crawling: NOT RUN.
- Real model artifact qualification remains pending; model inference remains BLOCKED.
- No Phase 2B.8/R5 security acceptance or permission change.


## DGA-GFX-0.5H - H.1 ABI contract and H.2 IP-pinned HTTPS/TLS bootstrap - 2026-11-29 Africa/Cairo

- Parent candidate: DGA-GFX-0.5G PR #52, exact parent head `4fb3a7feec9dcbc5e04ebeab54e54ca987ce389a`. PR #52 remains OPEN / DRAFT / UNMERGED and is the base of this stacked candidate. New implementation branch: `devagent-gfx-ip-pinned-https-20261129`.
- H.1 adds `Projects/DevAgent/Abi/GfxNativeWin64NetworkAbi.v1.json` and its JSON Schema. The contract names 21 allowed Windows APIs across Winsock, Secur32/Schannel and Crypt32, explicit argument/return type references, pointer/handle sizes, UTF-16 descriptors, x64 structures, error domains, memory ownership, and rejection rules. It pins RCX/RDX/R8/R9, 32-byte shadow space, 16-byte call-site alignment, stack-argument placement, nonvolatile GPR/XMM preservation, unwind and stack-probe obligations.
- H.1 also audits the exact Stage0 compiler blob `ee01ef77b068df5d149934fbf463c43b34c54bf3`. The parser/runtime do not yet expose generic typed native pointers/structures/handles/import declarations or signature-driven call lowering. The current IAT path is builtin-driven and hardcoded. The manifest is not consumed by Stage0 and does NOT prove native import or call execution.
- The contract includes current `SCH_CREDENTIALS` and `TLS_PARAMETERS`, stream-size metadata for Schannel, and a separate corrected legacy `SCHANNEL_CRED` layout explicitly marked deprecated. New native code must use `SCH_CREDENTIALS`; no legacy fallback is authorized.
- H.2 replaces the bootstrap crawler's DNS preflight + HttpWebRequest gap with one DNS resolution, whole A/AAAA answer vetting, direct numeric-IP Socket connect, and equality verification against the connected RemoteEndPoint. The selected DNS name remains the TLS target and Host header; proxy and redirect handling are not enabled.
- The IP policy is conservative and includes the IANA IPv4/IPv6 Special-Purpose registry allocations checked in this engineering pass. Mixed A/AAAA answer sets are rejected if any result is non-global or special-purpose. This is an embedded policy snapshot, not a runtime IANA update mechanism.
- TLS currently uses Windows .NET `SslStream` on the pinned socket, with the original DNS hostname passed as targetHost, explicit TLS 1.2, revocation checking enabled, and no custom certificate-validation callback. This is the bootstrap TLS facade, NOT Sharnou-generated direct SSPI/Schannel code. The future direct native API contract is described by H.1 but no native implementation was added.
- A bounded HTTP/1.1 parser rejects duplicate/folded headers, malformed lines, transfer/content-length ambiguity, unsupported transfer codings, compressed entities, chunk extensions/trailers and oversized body/header/framing. Redirect responses are returned but never followed. Robots, sitemaps and pages use the same transport.
- Security limitations remain: the PowerShell/.NET system DNS call is synchronous and not cancellable; no live TLS handshake fixture/public crawl has run; no generated Sharnou executable or native ABI probe exists. H.3 still must qualify certificate/SNI/name/revocation failures, peer mismatch, timeout/cancellation and cleanup using a controlled Windows fixture.
- Added offline H.1/H.2 PowerShell suites and a Windows workflow inheriting all 0.5G/0.5F/0.5E/0.5D/0.5C/0.5B/0.5A/0.3/0.4 regressions. Initial PR workflow run [46199243375](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46199243375) exposed one XMM register-list assertion mismatch; the manifest/schema were corrected to enumerate XMM6-XMM15 individually. Corrected code head `355bd8946310be641086375b0777a57ceb0487cb` passed run [46199380306](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46199380306) with H.1 19/19, H.2 28/28 and inherited 198/198. The later status/README synchronization head `6cea90d88b1e736a6dbdb35207433bd36d429d53` passed exact-head run [46199649760](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46199649760), again 245/245 total. These are Windows CI results for contract/static tests and managed bootstrap, not native FFI or live TLS.
- The native compiler import/ABI acceptance remains BLOCKED pending Issue #1 unwind/stack-probe gates, a reviewed typed call builder/IAT emitter, runtime ABI probes and native Windows API execution. Native Schannel handshake remains NOT IMPLEMENTED.
- Model artifact lock/readiness remains BLOCKED. No inference host, autonomous worker, background crawler, automatic seed discovery, unrestricted network access, default-branch write, merge or release was enabled.


## DGA-GFX-0.5H exact-head Windows qualification - 2026-11-29 Africa/Cairo

- Candidate branch: `devagent-gfx-ip-pinned-https-20261129`; exact tested code head before this status-only synchronization: `355bd8946310be641086375b0777a57ceb0487cb`.
- Draft stacked PR: [#54](https://github.com/Sharnou/Sharnou-Compiler/pull/54), based on DGA-GFX-0.5G PR #52 branch; PR #54 remains OPEN / DRAFT / UNMERGED. Parent PR #52 remains OPEN / DRAFT / UNMERGED and its exact head remains `4fb3a7feec9dcbc5e04ebeab54e54ca987ce389a`.
- Initial candidate run #3 [46199243375](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46199243375) failed one H.1 assertion because the test required XMM15 as an explicit item while the manifest encoded the register bank as a range. The manifest and schema were corrected to enumerate XMM6 through XMM15 individually; this was a test-contract consistency correction.
- Final tested code head `355bd8946310be641086375b0777a57ceb0487cb` passed Windows run #4 [46199380306](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46199380306), exact source head verified. Focused H.1 ABI contract suite: 19/19. H.2 pinned HTTPS/TLS parser suite: 28/28.
- Inherited exact-head Windows regression results: 0.5G 20/20; 0.5F 12/12; 0.5E 11/11; 0.5D 11/11; 0.5C 9/9; 0.5B 26/26; 0.5A 30/30; DGA-0.3 journal 30/30; DGA-GFX-0.4 adapter 49/49. Combined candidate total: **245 passed, 0 failed** (H.1 19 + H.2 28 + inherited 198). Workflow's artifact-lock gate also passed with model readiness still BLOCKED.
- H.1 remains a manifest/schema/static Stage0 audit only. The native compiler still has no general typed-import/FFI grammar, pointer/structure/handle types, signature-driven call builder, manifest consumer, Winsock/Secur32/Crypt32 IAT imports or runtime native ABI probes. The contract does not change those facts.
- H.2 has a Windows PowerShell/.NET bootstrap implementation: single DNS result set, conservative IANA special-purpose filtering, numeric IP Socket connect, RemoteEndPoint equality, bounded HTTP/1.1 framing and shared robots/sitemap/page transport. TLS is via Windows .NET SslStream on the pinned socket with original DNS targetHost, TLS 1.2, revocation check true, and no custom validation callback. It is NOT a Sharnou-generated Winsock/SSPI/Schannel implementation.
- No live trusted TLS fixture, certificate/revocation failure fixture, live public crawl, actual DNS rebinding integration test, cancellable resolver or native executable was run/generated. .NET DNS resolution remains synchronous. H.3 and native FFI/Schannel remain BLOCKED.
- No unrestricted or background crawler is enabled; EnableNetwork remains explicit. Do not allow unattended arbitrary-domain crawling based only on offline fixture tests. Model readiness remains BLOCKED. No default-branch change, merge, release, compiler-wide FFI change, process-authority change, or Phase 2B.8/R5 change occurred.


## DGA-GFX-0.5H.3 implementation and exact-head qualification - 2026-11-29 Africa/Cairo

- Starting source head: `d27c325f79ba2abd1ca6c8ee5c835a779f81f400` on `devagent-gfx-ip-pinned-https-20261129`, stacked in draft PR #55 on top of H.2 draft PR #54. H.2 PR #54 remains OPEN / DRAFT / UNMERGED; H.3 PR #55 remains OPEN / DRAFT / UNMERGED.
- H.3 extracts numeric-only TCP connection and TLS establishment into private helpers used by the production bootstrap. TCP takes only an `IPAddress` and port, constructs a numeric `IPEndPoint`, and verifies the actual remote peer. The TLS helper repeats peer verification, uses the original DNS target host, pins TLS 1.2, enables platform revocation checking, supplies no certificate-validation callback, and disposes owned socket/stream resources on failure.
- H.3 loopback tests cover selected-IP stability after a simulated DNS answer change, numeric peer mismatch and socket cleanup, failed numeric connect, TLS 1.2 loopback handshake, hostname mismatch, untrusted self-signed certificate rejection, TLS 1.0-only server rejection, expiry-policy rejection, redirects, HTTP framing/body/header bounds, and stalled-response read deadline.
- Test certificates are created in CurrentUser My and removed during cleanup. No CurrentUser Root or LocalMachine trust store is written. The positive TLS 1.2 fixture uses a test-only exact leaf-thumbprint pin and still enforces DNS-name matching; the expiry fixture rejects `NotTimeValid`. Wrong-host, untrusted-chain and TLS-1.0-only negative cases exercise the production callback-free TLS helper. Therefore the positive fixture is **not** an OS-trusted-chain acceptance test.
- Initial H.3 run on `a9846e0667e71cfe8902b4737df57422a4e6320a` passed H.1 19/19 and H.2 28/28, then timed out during CurrentUser Root trust-store installation; all 198 inherited suites were skipped in that run. A subsequent attempt exposed the incorrect `System.Net.Security.SslProtocols` test type namespace. Both failures were corrected. The request-target control-character regex was also fixed and the H.3 step cap is 6 minutes.
- **Final exact-head Windows result:** code head `e08b4da5e9802f95a84c9430f8c5b636f3eef179`, run [46202610131](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46202610131), conclusion SUCCESS. H.1 19/19; H.2 28/28; H.3 21/21. Inherited regression breakdown: 0.5G 20/20; 0.5F 12/12; 0.5E 11/11; 0.5D 11/11; 0.5C 9/9; 0.5B 26/26; 0.5A 30/30; 0.3 journal 30/30; 0.4 GitHub adapter 49/49. **Inherited total 198/198; complete workflow 266/266; every workflow step succeeded.**
- The exact-head run does not qualify native Sharnou Winsock/SSPI/Schannel imports or a native HTTPS executable. DNS-change coverage is a deterministic numeric-pin simulation, not a race against a live mutable resolver; Windows/.NET DNS remains synchronous and non-cancellable; raw ClientHello SNI bytes are not captured; no signed CRL/revoked-leaf fixture is included; no public crawl was run.
- Network crawling remains explicit opt-in; arbitrary-domain unattended crawling remains unauthorized; external search/tokenizer/inference services remain prohibited; model readiness remains BLOCKED; Phase 2B.8/R5 authority is unchanged. No default-branch merge, release, production deployment, or process-execution authority change is authorized.
- Status: **H.3 MANAGED-BOOTSTRAP CANDIDATE / EXACT-HEAD WINDOWS QUALIFICATION PASSED / NATIVE TRANSPORT NOT IMPLEMENTED / NOT A MERGE OR DEPLOYMENT APPROVAL**.


## DGA-GFX-0.5H.4 milestone generation - 2026-11-29 Africa/Cairo

- User requested the next DGA-GFX milestone after H.3. Generated a design-only H.4 candidate, tracking issue [#56](https://github.com/Sharnou/Sharnou-Compiler/issues/56), on isolated branch `devagent-gfx-h4-native-typed-imports-20261129`.
- Starting point is the exact H.3 PR head `34c710f6ae49dab1d6f9e665808c5d0d3f091dca`. H.3 PR #55 remains OPEN / DRAFT / UNMERGED; H.2 PR #54 and H.1/H.2 parent chain remain open/unmerged.
- H.3 exact-head Windows run [46202779801](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46202779801) passed 266/266: H.1 19, H.2 28, H.3 21 and inherited DGA-GFX regression 198. This is managed-bootstrap qualification only.
- Added `Docs/DGA-GFX-0.5H.4-NATIVE-TYPED-IMPORTS.md`. It defines a strict v1-manifest-backed native Win64 import path using the existing H.1 manifest (53 types, 17 structures, 21 imports across Ws2_32.dll, Secur32.dll and Crypt32.dll), automatic register/stack argument lowering, PE32+ import emission, independent final-PE import verification, and a bounded WSAStartup/WSACleanup runtime smoke test that performs no DNS or socket connection.
- Added H.4 proposal to `Docs/AI-DEVELOPMENT-PLAN.md`, with explicit state **GENERATED / DESIGN CANDIDATE / IMPLEMENTATION NOT STARTED**. Updated the existing H.1-H.3 regression workflow's push branch filter so this H.4 design branch will rerun H.1/H.2/H.3 and inherited 198 regressions when documentation changes.
- Critical dependency: H.3's Stage0 source blob `ee01ef77b068df5d149934fbf463c43b34c54bf3` is still the older compiler. ABI candidate PR #16 (head `2b5e293a053b82925ddac4d07668114323f7fa08`) and PR #17 (head `3272a095dd697541f7f3fd4d0a6636178028b8ca`) are separate OPEN/unmerged branches. H.4 requires an exact merge-base/file/blob reconciliation and reviewed integration. It must not assume that stack probing, .pdata/.xdata, the 16-argument ABI probes or the checked IAT stack marshaller already exist on its base.
- Remaining Issue #1 gates called out by H.4: complete signature-driven marshalling of the first four register arguments as well as stack arguments (PR #17 still manually preloads registers at imported call sites); Windows OS-level unwind-walk/exception-dispatch qualification; exact ABI type/structure verification. Issue #1 stays OPEN until all its acceptance gates pass.
- H.4 explicitly does not implement DNS, socket connections, TLS, HTTP, crawler activation, public network use, model inference or process authority. H.5/H.6/H.7/H.8 are roadmap proposals only and depend on H.4 acceptance.
- No compiler source, native runtime, PE linker, verifier, API implementation or executable has been modified/generated by this milestone-planning task. The H.4 branch's push workflow [46203631718](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46203631718) passed on exact docs-branch head `f9c6297e1863ddaad882385ae32d69e380cb32d8`: H.1 19/19, H.2 28/28, H.3 21/21 and inherited DGA-GFX 198/198 (266/266); every workflow step passed. This is a regression guard for the H.3 parent chain and H.4 documentation branch, **not H.4 implementation evidence**. No Windows native typed-import test has run. No default-branch change, merge, release, model activation or Phase 2B.8/R5 change has occurred.
- Current status: **H.4 DESIGN CANDIDATE GENERATED / ABI PREREQUISITES NOT YET INTEGRATED / IMPLEMENTATION NOT STARTED / NETWORK AND MODEL READINESS BLOCKED**.


 
## DGA-GFX-0.5H.4.0 ABI dependency reconciliation - 2026-11-29

- Created dedicated H.4.0 tracker [issue #58](https://github.com/Sharnou/Sharnou-Compiler/issues/58) and isolated audit branch `devagent-gfx-h4-0-abi-reconcile-20261129`, based on H.4 design head `ec37ef598fe1db88a80c53436f7ee11ede39442e`.
- Static graph reconciliation is documented in `Docs/DGA-GFX-0.5H.4.0-ABI-FOUNDATION-RECONCILIATION.md`. H.3 head `34c710f6ae49dab1d6f9e665808c5d0d3f091dca`, PR #16 `2b5e293a053b82925ddac4d07668114323f7fa08`, PR #17 `3272a095dd697541f7f3fd4d0a6636178028b8ca`, and common base `f80dae6fc6efccce84bc733a7529664085b3250e` were compared. H.3 Stage0 blob `ee01ef77b068df5d149934fbf463c43b34c54bf3` and PE verifier blob `3606b57920043882a2277ad41fd0e0578156944a` equal the common-base blobs.
- PR #17 is a strict descendant of PR #16 (31 ahead, zero behind); it is the preferred source candidate for a path-limited ABI transplant. No whole-branch merge is approved.
- PR #17's stack/unwind and runtime ABI candidate tests passed on its own head in runs `45719391264` and `45719391201`. Its IAT helper only marshals stack arguments; call sites still manually prepare RCX/RDX/R8/R9. H.4.0 must replace this with signature-driven lowering for all register and stack arguments.
- No `RtlLookupFunctionEntry` / `RtlVirtualUnwind` OS runtime-walk test was found. Structural validation of unwind records is not sufficient to close this gate.
- PR #18 current head `ffd6dc9bd7ea086d01d79d89b7675629e41f6ada` contains the separate native process broker. Runs `45772673929` / `45772673986` refer to older commit `3cefcd4dc9ecdd68dee137749a1dbd27f145e88c`; PR #18 is excluded from H.4.0.
- Baseline provenance: PR #17 M1-M6 manifest pins archive SHA-256 `0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164`, but explicitly records `members_verified_against_original_sha256_manifest=false`. The runner checks payload and embedded member hashes, not original archive bytes/original `SHA256SUMS.txt`. The separate R25-R4 archive SHA-256 is `CA01AEACB2E35C6E8039E58F15202A01399DAEA3E0A24E7B4D357772C8EF1274`; comparison remains pending.
- Status: **H.4.0-A STATIC RECONCILIATION COMPLETE; H.4.0-B/C/D/F NOT STARTED; H.4.0-E BLOCKED; ABI NOT ACCEPTED.** No source transplant, compiler change, executable generation, native import, DNS/socket/TLS/HTTP/crawl, model activation, process broker, or process-authority change occurred.


## Latest engineering session - H.4.0-D.5 qualification and H.4.0-E kickoff - 2026-11-29

- Read the mandatory current-branch preflight files: `AI_START_HERE.md`, this session state, `Docs/AI-DEVELOPMENT-PLAN.md`, `Docs/AI-ISSUE-REGISTER.md`, `README.md`, the H.4 ABI foundation record, and D.5 source/test documentation before changing the repository.
- Starting implementation head: D.5 branch `devagent-h4-d5-leaf-large-frame-20261129`, SHA `f830cbccb8ede41566bac9d4aa1ad582692819e9`.
- Rechecked D.5 exact-head Windows runs: push [#46280385942](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46280385942) and PR [#46280391409](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46280391409), both SUCCESS on `f830cbccb8ede41566bac9d4aa1ad582692819e9`. PR job log confirms D.5 **11/11**, exact runtime markers `601,602,603,604,1,701,702,703,704,1`, decoded frame sizes `[4400,548384,17184]`, the generated stack-probe helper has no .pdata row, and all three malformed PE negative cases are rejected. The inherited D.1-D.4, H.4.0-B/C, and other workflow gates passed in that same run.
- PR #66 (D.4) remains OPEN / UNMERGED / ready for review. PR #67 (D.5) remains OPEN / UNMERGED / draft. No merge was performed.
- Created H.4.0-E tracking issue [#68](https://github.com/Sharnou/Sharnou-Compiler/issues/68).
- Created isolated E branch `devagent-h4-e-baseline-provenance-20261129` from the exact D.5 head above. Added `Docs/DGA-GFX-0.5H.4.0-E-BASELINE-PROVENANCE-AND-COMPARISON.md` (commit `3274e6c246375acafa4ee6b493eef055e62ae14a`) and `Tests/BaselineProvenance/evidence.v1.json` (commit `8880e0f23d3e06d2e0cbe278083e6158147a1f39`).
- H.4.0-E's current evidence state is deliberately **BLOCKED / NOT RUN**: the M1-M6 raw ZIP and original `SHA256SUMS.txt` bytes are not materialized in the D.5 branch; the R25-R4 release-body attachment is identified but its raw bytes have not been materialized; cross-archive inventory/content comparison has not run; no E-specific PowerShell 5.1 audit or 83-case replay has run.
- Preserve the pinned M1-M6 archive hash `0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164`, sidecar hash `61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9`, payload hash `3dd1d7417874159c0bc625edbbc1e8cee1ae7d8a6ea42f30b4dd80ba92102748`, and R25-R4 hash `CA01AEACB2E35C6E8039E58F15202A01399DAEA3E0A24E7B4D357772C8EF1274`. Do not synthesize missing archive bytes or infer baseline equivalence from 83/83 totals.
- No compiler code-generation, test source, ABI, workflow, default-branch, release, inference, process-broker, or security-authority changes were made. No H.4.0-E Windows test was executed.
- **Next action:** obtain the exact owner-approved M1-M6 ZIP, original sidecar and R25-R4 ZIP bytes; implement the deterministic fail-closed archive/sidecar auditor with synthetic adversarial tests; only then run the two inventory comparison and exact-head Windows 5.1 baseline replay gates.


## H.4.0-E update - archives acquired and baseline divergence established - 2026-11-29

- Retrieved the exact M1-M6 original ZIP and R25-R4 ZIP from the user Library and materialized raw bytes in the session audit workspace.
- M1-M6 original archive: 95,939 bytes, SHA-256 0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164; 126 file entries; ZIP CRC PASS.
- Embedded M1-M6 SHA256SUMS.txt: 12,820 bytes; SHA-256 61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9; 125 sidecar records exactly match all 125 non-sidecar files, zero malformed/duplicate/missing/unlisted/mismatching entries.
- R25-R4: 1,526,590 bytes; SHA-256 CA01AEACB2E35C6E8039E58F15202A01399DAEA3E0A24E7B4D357772C8EF1274; 611 files, no duplicates, ZIP CRC PASS.
- Independent content/path comparison classification is DIFFERENT: M1-M6 126 files, R25-R4 611; 126 common; 111 byte-identical; 15 changed common; M1-M6-only 0; R25-R4-only 485. Changes include test-runner scripts, a negative test fixture, PE verifier and packaging scripts. In the negative fixture, the pristine M1-M6 if statement became elif in R25-R4.
- M6 original historical compiler gate is recorded FAILED for import-table overlap. The separate ImportTable Fix1 hotfix and corrected M6 compatibility replay are distinct. The provenance supplement reports 83/83 but does not bind each result to the exact Fix1 compiler SHA or supply runner SHA/invocation. No compiler baseline authorization is inferred.
- H.4.0-E code now supports verifying the SHA256 sidecar directly from a ZIP member with an archive root prefix; E.1 synthetic Windows qualification is pending a completed exact-head workflow.
- The Windows PowerShell 5.1 auditor has not yet run against the historical ZIPs; the independent Python comparison is supplementary, not Windows CI. The original M1-M6 83-case source suite has not yet been replayed on the current H.4 candidate head.
- No D.1-D.5 code was changed; no PR was merged. H.4.0-F is not started and final ABI acceptance is not claimed.
- Next: inspect the exact E.1 Windows run logs, fix any test-only defects, obtain green exact-head push and PR runs, then run the Windows auditor against both archives and publish deterministic PowerShell inventories/diff. After that, replay the preserved 83 M1-M6 cases under a separately tracked temporary Stage 7A compatibility adapter.


## Latest engineering session - H.4.0-E.2 real archive Windows attestation design - 2026-11-29

- Reviewed the current E branch and its exact-head test evidence. The initial E.1 Windows PR run [#46286561496](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46286561496) failed at Test-BaselineArchiveAudit.ps1 line 132 because a one-result Where-Object pipeline was treated as a scalar under PowerShell StrictMode and then queried for Count. Inherited H.1-H.4.0-D checks passed before this failure.
- The fix is already present in the E parent branch at commit `949f2248914ba57523d4abe94081a51dc7286c84`: the filtered result is wrapped in an explicit array before Count is inspected. Exact-head Windows push run [#46286859735](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46286859735) and PR run [#46286864143](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46286864143) were IN_PROGRESS when E.2 was created. No green result is inferred.
- Created [issue #71](https://github.com/Sharnou/Sharnou-Compiler/issues/71) for H.4.0-E.2: Windows PowerShell 5.1 real-archive attestation. Created branch `devagent-h4-e2-windows-real-archive-audit-20261129`, based on the E repair head. Added the E.2 design at `Docs/DGA-GFX-0.5H.4.0-E.2-WINDOWS-REAL-ARCHIVE-ATTESTATION.md` and machine-readable input/evidence state at `Tests/BaselineProvenance/windows-real-archive-evidence.v1.json`.
- Built local evidence package `H4.0-E-Archive-Evidence-Package-20261129.zip`: size 1,639,853 bytes, SHA-256 `6e9e7e496e2ac718234c6688108a1534f8828098e6517d546817ad0d638f6be6`. It preserves the two original ZIPs, the M1-M6 original internal SHA256SUMS, and supplementary inventory/comparison reports. It must be attached to issue #71 or placed at a stable owner-controlled HTTPS location before GitHub Actions can consume it; the runner cannot read the ChatGPT working container.
- Raw-byte review confirms M1-M6 archive 95,939 bytes / 126 entries / SHA-256 `0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164`; embedded sidecar 12,820 bytes / 125 member rows / SHA-256 `61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9`; R25-R4 archive 1,526,590 bytes / 611 entries / SHA-256 `CA01AEACB2E35C6E8039E58F15202A01399DAEA3E0A24E7B4D357772C8EF1274`.
- Supplementary independent comparison is DIFFERENT: 126 M1-M6 files, 611 R25-R4 files, 126 common paths, 111 identical common files, 15 changed common paths, zero M1-M6-only paths, 485 R25-R4-only paths. These counts are not yet a Windows PowerShell audit result.
- Updated the Windows workflow's E.2 branch and PR-base filters and included the E.2 design/manifest paths. The E.2 PR will still require E.1.1 to pass and the evidence-package download URL to be pinned before implementing or running the real-archive job.
- E.3 (M1-M6 83-case suite replay) and E.4 (historical failure/Fix1/owner baseline adjudication) remain separate follow-on gates. H.4.0-F has not started.
- No archive member was executed. No compiler/ABI source was modified. No default-branch write, merge or release was performed. Model readiness remains blocked.


## H.4.0-E.1.2 follow-up - exact Windows failure and correction - 2026-11-29

- Exact E.1.1 PR run [#46286864143](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46286864143) and push run [#46286859735](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46286859735) completed FAILURE on `949f2248914ba57523d4abe94081a51dc7286c84`.
- The scalar `.Count` test-harness failure was fixed, but the next assertion revealed an inventory contract omission: `audit.pathRootPrefix` was not emitted by the module.
- Corrected in E branch commit `bfe73f4cedb59231e9814fc1bf21daff6ba3a17a` by including the configured prefix in the serialized audit metadata. This preserves original file paths/member bytes and enables comparator validation of the canonical path transform.
- New exact-head Windows push run [#46287574946](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46287574946) and PR run [#46287579663](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46287579663) are running on `bfe73f4cedb59231e9814fc1bf21daff6ba3a17a`. No pass is claimed.
- H.4.0-E.2 design branch/PR #72 has been synchronized with the root-prefix metadata correction. It remains design-only and blocked on E.1.2 Windows success plus an owner-provided stable package URL for the Windows hosted runner.


## Latest engineering session - H.4.0-E.1.2 qualification and E.2 execution implementation - 2026-11-29

- Rechecked the exact E.1.2 commit `bfe73f4cedb59231e9814fc1bf21daff6ba3a17a`. Windows push run [46287574946](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46287574946) and PR run [46287579663](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46287579663) both completed SUCCESS on that identical source SHA. The E.1 synthetic archive suite reported 48/48 on both runs, with inherited H.1-H.4.0-D checks successful. E.1.2 is therefore WINDOWS QUALIFIED; earlier pending wording in this file is superseded.
- Verified the evidence package bytes materialized from the Library: 1,639,853 bytes, SHA-256 `6e9e7e496e2ac718234c6688108a1534f8828098e6517d546817ad0d638f6be6`; outer ZIP has 10 entries and its CRC/decompression check passes. This is a working-environment byte check only, not a GitHub-hosted Windows download.
- Added `Tools/BaselineProvenance/Invoke-H4EvidencePackage.ps1` to the E.2 draft branch. It implements pinned HTTPS download, strict URL/host policy, pinned length/digest, safe bounded ZIP intake, inner archive/sidecar identity validation, separate Windows PowerShell 5.1 execution of the repository archive runner, full member-inventory comparisons against supplementary reports, and an evidence run manifest with tool/output hashes.
- Added `Tests/BaselineProvenance/Test-H4EvidencePackagePreflight.ps1` and workflow gates. E.2 real-archive execution and report upload are conditional on the evidence manifest having a real immutable HTTPS URL and exact allowed-host entry. If these are absent, the workflow records E.2 as blocked/skipped rather than claiming a pass.
- Updated `Tests/BaselineProvenance/windows-real-archive-evidence.v1.json`: E.1.2 PASS and exact SHA/run IDs are recorded; E.2 remains BLOCKED_ON_EVIDENCE_PACKAGE_PUBLICATION; E.3/E.4 are NOT STARTED; H.4.0-F is CLOSED_NOT_STARTED.
- The package URL is still NOT PROVIDED to GitHub Actions. No E.2 Windows real-archive audit has run and no E.2 evidence artifact exists. The owner must publish the exact package at a stable HTTPS URL and record its host/URL in the manifest before the real audit step can run.
- PR #72 remains a draft, unmerged candidate. The newly added PowerShell runner and workflow require exact-head Windows CI; no test pass is claimed for these new files in this session. No default-branch write, merge, release or archive-member execution occurred.
- E.3 (original M1-M6 83-case replay) and E.4 (historical M6/Fix1 adjudication) remain not started. H.4.0-F remains closed. Model readiness and R5 security boundaries remain unchanged.


## E.2.1.2 - Preflight state synchronization correction - 2026-11-29

Candidate `17fae47f4f363008f199ebd06fb06bc7f93ddbc1` failed both exact-head Windows push/PR workflows [#46298155738](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46298155738) and [#46298162300](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46298162300) at the final E.2 preflight assertion, after the E.1 48/48 synthetic suite passed. The runner's MIME-neutral changes and SHA-before-ZIP ordering were not executed because preflight stopped first.

Root cause: the manifest's `evidence_state.e2_windows_audit` was set to `RETRY_PENDING_CONTENT_TYPE_NEUTRALIZATION`, while the preflight contract intentionally required `READY_FOR_EXACT_HEAD_WINDOWS_EXECUTION`. This was a state synchronization defect, not an archive, TLS, or package-content failure.

The corrective manifest-only commit `f552208acfeb40383a07fa02984a6e73ee02ef76` restores `READY_FOR_EXACT_HEAD_WINDOWS_EXECUTION` while keeping the previous attempt recorded separately in `last_attempt`. It leaves package/hash verification and all real archive audit results pending. Exact-head Windows push [#46298594336](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46298594336) and PR [#46298598806](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46298598806) are queued/in progress; no result is inferred.

**Disposition:** E.2.1 remains awaiting exact-head Windows qualification. E.2 remains NOT PASSED. E.3/E.4 NOT STARTED. H.4.0-F CLOSED.


## H.4.0-E.2.1.4 - Outer package member-bound correction - 2026-11-29

The corrected intake runner at PR head c842d1c7bd560305dc7360562a13f58e6506967c passed parser validation, the immutable package preflight, publication gate and E.1 synthetic archive suite (48/48). Windows PR run [#46299152969](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46299152969) then downloaded the evidence package and verified its exact byte length (1,639,853) and SHA-256 (6e9e7e496e2ac718234c6688108a1534f8828098e6517d546817ad0d638f6be6).

It failed at outer ZIP member validation because Archives/Sharnou-Milestone7D2-R25-R4-ManifestCount-Fix-Reissued.zip expands to 1,526,590 bytes, exceeding the generic 600,000-byte cap. The failure artifact h4-0-e2-windows-archive-evidence-c889a11b2c9b6b4a234f30a8de391b599d3d741f (682 bytes, SHA-256 fb56a35ceca78216095733e23e3626229270d83ed3c343b80502d4153d66c5ec) confirms: body download complete; outer SHA verified; outer package ZIP opened; original Windows archive audit not started; archive members not executed.

Corrective code adds manifest-bound exact limits for:
- M1-M6 archive: 95,939 bytes.
- Original M1-M6 sidecar: 12,820 bytes.
- R25-R4 archive: 1,526,590 bytes.

Those lengths must match exactly before extraction. Supplementary package files retain the 600,000-byte default and the aggregate expansion ceiling remains 3,000,000 bytes. The extraction function receives the validated per-path limit, rather than a generic cap. The original package/archive bytes and expected comparison remain unchanged.

The tested PR workflow used merge ref refs/pull/72/merge at c889a11b2c9b6b4a234f30a8de391b599d3d741f, based on candidate PR head c842d1c7bd560305dc7360562a13f58e6506967c. The new member-bound changes require a fresh Windows workflow before any E.2 acceptance.

**Current:** E.2.1.4 implementation committed; current-candidate Windows qualification pending. E.2 NOT PASSED. E.3/E.4 NOT STARTED. H.4.0-F CLOSED. PR #72 remains draft and unmerged.


## H.4.0-E.3 current engineering handoff - 2026-11-29

E.2 has been accepted on exact head `8f3c281eee24ccc9564216a31a70edb024020b99`, with Windows push run [46304342502](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46304342502), PR run [46304347716](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46304347716), and inspected push artifact `15327492786` (130,953 bytes; SHA-256 `2d8ac71e1b7403791aa3a2cc4253e284987b0009f1804d9c616906f382cdbe73`). Independent evidence review completed 40 checks. The real archive results are M1-M6 126/126, original embedded sidecar 125/125, R25-R4 611/611, and full comparison DIFFERENT (126 common, 111 identical, 15 changed, 0 M1-only, 485 R25-only).

E.3 implementation adds a bounded five-suite Windows PowerShell 5.1 replay for the original M1-M6 case inventory: Stage 2 25, Stage 4 20, PE verifier 4, Stage 5 25, Stage 6 9. The workflow passes the verified M1-M6 archive from E.2 into E.3 within the same run. E.3 rechecks E.2 manifest output hashes and tool hashes, independently verifies the original archive and sidecar, extracts a pristine tree, and verifies a separate 126-file execution-tree copy byte-for-byte. It executes the original archived compiler and PE verifier at their pinned SHA-256 identities and invokes all five original suite drivers unmodified. The Stage 2 `if (1)` negative fixture is preserved; no adapter, current H.4 toolchain, R25-R4 or Fix1 substitution is used.

The E.3 result is NOT YET QUALIFIED. Acceptance remains exactly 83 executed, 83 passed, zero failed, zero skipped, all five summaries and exit codes consistent, plus an independently inspected exact-head Windows artifact. The original historical M6 import-table gate remains FAILED. E.4 remains NOT STARTED; H.4.0-F remains CLOSED_NOT_STARTED. PR #72 remains draft/open/unmerged. No baseline substitution, merge, release or default-branch change is authorized.


### H.4.0-E.3 preflight source-token fix - 2026-11-29

Exact-head Windows run \`46312335487\` passed H.1 through H.4.0-D.5, E.1 (55/55) and E.2 immutable-package preflight, then stopped at E.3 preflight assertion \`E.3 preserves original archive bytes.\`. The defect was in the preflight test expression: double-quoted PowerShell text interpolated \`$false\`, so it did not search for the literal script token \`original_archive_bytes_modified=$false\`. Correct the test by assigning a single-quoted literal token to \`$archiveInvariantToken\`; also assert the original archived compiler and verifier source paths. The failure occurred before the E.2 download/audit and before any original M1-M6 suite execution. The next exact-head push must re-run the full inherited workflow; E.3 remains IMPLEMENTED_NOT_YET_EXECUTED pending Windows qualification and evidence inspection. Historical M6 failure remains FAILED_PRESERVED; E.4 NOT_STARTED; H.4.0-F CLOSED.


## Latest engineering session - H.4.0-E.3.1 rejected-PE capture implementation - 2026-11-30

- Working branch: `devagent-h4-e3-1-pe-capture-20261130`; latest implementation head observed: `a84377de525d30937c52d0c0450ade1118b2c373`. PR #75 is OPEN / DRAFT / UNMERGED, stacked on PR #72. Its title now states the actual gate: retain and inspect rejected PE bytes before compiler repair.
- Historical E.3 failure is confirmed: run #46313284224 executed 79/83, passed 36, failed 43, skipped 0. The archived M1-M6 compiler failed the Hello prebuild with `Import descriptor has a missing name or IAT.`; its cleanup path deleted the PE. That execution retained no rejected PE bytes. The descriptor defect remains unidentified.
- The first gzip-packed E.3.1 forensic runner was invalid. The raw-DEFLATE Windows recovery run #46325027108 / artifact #15335575898 showed a 9,065-byte payload expanding to 31,240 bytes with candidate SHA-256 `f11570b71fefeece29e01ced2a7ade2924117030d475022a19fd14b3adf6fb5b`, not the reviewed expected source hash `8b350335a2d2dc18b6cf3b803d13b0300e18e59e89b06db1393f405999ac65e3`. The source candidate was not executed. The corrupt gzip payload, launcher, helper and dedicated recovery workflow were removed from this candidate branch.
- Replaced that path with readable `Tools/BaselineProvenance/Invoke-H4M1M6ImportForensics.ps1`. It binds to the same-run E.2 evidence and archive hash; extracts only the pinned original compiler, verifier and Hello source; applies an exact-one-match cleanup-catch change to a disposable diagnostic compiler copy; runs the original archived verifier; retains `Rejected-Hello.exe` before parsing; computes its SHA-256; records stdout/stderr and the diagnostic compiler; and rechecks archive/compiler/verifier and diagnostic workspace immutability.
- The independent bounded PE32+ parser reports actual headers, data directories, section mapping, calculated import/IAT intersection, raw descriptor bytes and five DWORD fields, the all-five-zero terminator condition, bounded Name-RVA strings, and lookup/IAT thunk observations. It contains no fixed historical descriptor-index or overlap-size acceptance rule. Root-cause state remains `UNIDENTIFIED_PENDING_INDEPENDENT_REVIEW`.
- Added seven synthetic parser scenarios: valid terminator, missing Name, missing FirstThunk, computed directory overlap, truncated descriptor mapping, missing in-range terminator, and unmapped Name RVA. `Test-H4M1M6ImportForensicsPreflight.ps1` requires Windows PowerShell 5.1 AST parsing and runs these cases in a child PowerShell process.
- Static repository review confirmed the runner/preflight source tokens, removal of gzip recovery dependencies, and workflow ordering. This is source review only, not Windows qualification.
- Exact-head push run #46326033258 is running on `a84377de525d30937c52d0c0450ade1118b2c373`. At the last observation H.1, H.2, H.3, DGA-GFX-0.5A-G, DGA-GFX-0.3 and DGA-GFX-0.4 had passed; H.4.0-B was still running. E.3.1 preflight and capture had not yet run. Do not claim a Windows pass or a retained PE until the exact-head job and artifact are inspected.
- No compiler-generation source, historical archive, archived compiler, archived verifier, default branch or release was changed. The only compiler modification is the intentionally isolated diagnostic copy created at runtime; the original source bytes are hash-checked and never edited. No compiler repair has started.
- **Next:** inspect exact-head run #46326033258; repair only forensic harness defects if the E.3.1 parser/preflight fails; once E.2 supplies the pinned archive, inspect the E.3.1 artifact's actual `Rejected-Hello.exe` bytes independently against `pe-import-forensics.v1.json`. E.3.2 remains blocked until that byte-level review identifies the actual defect.


## Latest engineering session — H.4.0-E.3.1 independent PE review and E.3.2 Fix1 — 2026-11-30

- E.3.1 exact-head Windows run [46327171218](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46327171218) retained the real rejected `Rejected-Hello.exe` (4,608 bytes; SHA-256 `a8fe26a8468412033141a52f5030bd228788a9fc4ee96aeb940ff8edcaebdc1e`) in artifact [15336187946](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46327171218/artifacts/15336187946). The archive/compiler/verifier immutability checks passed.
- Independent byte-level review is complete. Import directory RVA `0x3000` / size `0xB4`; IAT directory RVA `0x3070` / size `0x108`; their intersection is 68 bytes. Descriptor slot 8, required to be all zero at RVA `0x30A0`, contains `b632000000000000c432000000000000d4320000` (OFT `0x32B6`, Name zero, FirstThunk `0x32D4`). The third import set's IAT starts at this exact slot. Root cause: the archived import builder places IAT arrays inside the descriptor array, overwriting descriptor rows and the null terminator. The PE verifier is correctly rejecting the malformed image.
- Durable evidence: `Docs/H4-E3.1-INDEPENDENT-PE-REVIEW-2026-11-30.md` and `Tests/BaselineProvenance/independent-import-review.v1.json`. E.3.1 is complete as a capture/review milestone; it did not repair or alter the historical compiler.
- E.3.2 adds a separately hashed Fix1 source transform on branch `devagent-h4-e3-2-import-layout-fix1-20261130`, PR #76 (draft, stacked on PR #75). It reserves eight descriptors plus the 20-byte null descriptor, allocates a contiguous aligned IAT block at .idata offset `0xB8` (size `0x108`), remaps every archived IAT code fixup through one generated map, and adds fail-closed range/termination/descriptor checks. Only the disposable execution-tree compiler copy is transformed; the frozen archive, sidecar, archived verifier and five original suite drivers remain unchanged.
- The original E.3 run remains a separate historical observation: 79 executed, 36 passed, 43 failed, zero skipped. It is not rewritten or replaced by Fix1 evidence.
- A Windows Fix1 regression attempt on run [46332487724](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46332487724) exposed a test-fixture edge case: the source-table regex required a trailing newline after a here-string's final closing brace. The regex was corrected to accept EOF, and a negative range test was added for the full legacy IAT slot span.
- The E.3.2 runner now gates compiler transformation on the actual same-run E.3.1 PE file hash and same-run parser report bytes, including the exact malformed descriptor, both data-directory ranges and the 68-byte overlap. This prevents a manifest-only assertion from authorizing the repair.
- Current exact-head Windows run: [46333190686](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46333190686), commit `244b7ae83b059b5f40399989b965c69a68cb42af`, completed SUCCESS. E.3.2 Fix1 artifact [15338912261](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46333190686/artifacts/15338912261) independently inspected: 83/83 pass, all 44 PE inventory entries and 64 evidence entries hash-match, Hello.exe SHA-256 `8371aad207135aa2213e963b9223dec006ca2db8578bdb215e68bd59dbe4d23e`. Its import directory is `[0x3000,0x30B4)`, IAT directory `[0x30B8,0x31C0)`; all-zero descriptor terminator at `0x30A0`; 25 imports and non-overlapping section-backed tables.
- The same run's unmodified original replay artifact reports 79 executed, 36 passed, 43 failed, 0 skipped, preserving the historical failure. Fix1 compiler source SHA-256 `3fc07abc876686820569a30b078a57dc34638a505a9df8f2232114ad07cd9d13`; archived verifier unchanged and five original suite drivers hash-identical.
- Status: root cause IDENTIFIED; isolated Fix1 Windows qualification PASS 83/83; historical failure PRESERVED; baseline authorization NOT GRANTED; E.4 NOT STARTED; H.4.0-F CLOSED. PR #76 remains OPEN / DRAFT / UNMERGED. Do not merge or release without owner approval.

## Latest engineering session — CA-2026-11-30 compiler integrity audit — 2026-11-30

- Started the broader compiler audit on branch `devagent-compiler-audit-20261130`, draft PR #78, with a staged CA-1 through CA-6 plan. The frozen E.3.2 83/83 result remains an explicit reference and all audit changes are separate candidates.
- CA-1 pre-fix Windows mutation campaign run [46385155224](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46385155224) confirmed the unchanged verifier accepted five malformed PE variants: undersized IAT data directory, import/IAT directory overlap, IAT/lookup mismatch, nonzero IAT terminator, and overlapping FirstThunk arrays. Artifact #15360303530 contains the clean baseline, five mutations and pre-fix JSON.
- CA-1.1 verifier patch in PR #79 adds directory separation, complete FirstThunk range coverage, 8-byte alignment, raw backing, pairwise array disjointness, byte-matched IAT/lookup values and mandatory IAT terminators.
- During integration, the hardened verifier discovered a separate Stage0 emitter defect: USER32 IsWindow's FirstThunk array at `.idata+0x168` ended at `0x178` including its terminator, but the following KERNEL32 group started at `0x170`. CA-1.2 fixed the generator separately in PR #80, moving the group to `0x178` and synchronizing all offset mappings.
- Combined tested head `b1fb9a703e44a691d76726d5472444bd68dfcd2e` passed exact-head Windows push run #46387172493 and PR run #46387209850. H.4.0-B passed. The post-fix mutation suite passed 119 assertions; all five malformed images were rejected with exact expected diagnostics; observation JSON reports 0/5 accepted. Artifact #15361222219 (9,783 bytes; SHA-256 `c5402c6e1c349732be6038bff44f508a61902788647036a22396c3368a8406e8`) was downloaded and independently inspected.
- Independent parsing of `AuditBaseline.exe` (8,704 bytes; SHA-256 `c43ec6a671c47110114ea40e099c99e28ec3d7ab1dd02611a21e9a3fac470aff`) confirmed AMD64/PE32+, 11 descriptors, 33 API imports, zero descriptor terminator, import directory `[0x3680,0x3770)`, IAT directory `[0x3070,0x31D0)`, 11 disjoint section-backed FirstThunk arrays, matching lookup/IAT qwords and zero terminators.
- The same exact-head workflow passed the frozen E.3.2 candidate at 83/83 and preserved the historical original M1-M6 result of 79/83 (36 pass, 43 fail, 0 skipped). Archive/sidecar/frozen tests were not modified. No baseline authorization or default-branch change.
- PRs #78/#79/#80 remain OPEN / DRAFT / UNMERGED. CA-1 is qualified on the isolated combined stack. CA-2 through CA-6 remain planned and unexecuted. The audit is not complete; do not promote or release without explicit owner authorization.


## Latest engineering session - CA-2026-11-30 compiler integrity audit - 2026-11-30

CA-2.2 is now Windows-qualified on exact code/workflow head `db60699bceb25f1b2eeaaba77715177fbe95dd8f`, workflow [46405082448](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46405082448). Boundary artifact #15370849472 records 13/13 cases and assertions. The compiler rejects excessive expression/unary/block/semantic depth with source-located diagnostics before stack exhaustion; accepted boundary cases compile and pass PE verification. The 768-module acyclic graph remains a passing control and a two-module cycle is rejected.

The same full workflow reran the frozen E.3.2 candidate at 83/83 in artifact #15371399658. The original unmodified M1-M6 compiler replay remains 79 executed / 36 passed / 43 failed / 0 skipped. Neither historical result nor the frozen five drivers/archive/sidecar/verifier were modified.

CA-4 is now the next audit target. Initial static review suggests the verifier validates that AddressOfEntryPoint lies in .text and separately validates .pdata RUNTIME_FUNCTION entries, but may not require the entry point to equal/be covered by the first function's BeginAddress/EndAddress. This is a **hypothesis only**. CA-4.1 must mutate a fresh compiler-generated PE and run the unchanged verifier on Windows. Do not change verifier/compiler code until actual mutation acceptance or rejection is recorded.

CA-1 and CA-2.2 are Windows-qualified on isolated candidate stacks. CA-3 and CA-5.2 remain separate candidates (CA-5.2 Windows-qualified). CA-6 remains open. The broad audit is not complete. PRs #78/#79/#80/#85/#86/#87/#88/#89 remain open/draft/unmerged. Baseline promotion, default-branch change and release are not authorized.

## Latest engineering session — CA-4.3/CA-4.4 section-header audit and repair — 2026-11-30

- CA-4.3 pre-fix audit PR #93 proved three independent verifier gaps on Windows run [46428342466](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46428342466): undersized SizeOfHeaders, executable .idata and writable .reloc were all accepted by the unchanged verifier. Artifact #15383715990 retains the baseline and all three malformed PEs; its ZIP and embedded JSON hashes were independently checked.
- CA-4.4 repair PR #94 updates only the isolated verifier candidate plus audit harness. It validates the entire aligned header/section-table extent and enforces .idata/.reloc permissions. Full Windows run [46429244052](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46429244052) completed SUCCESS on code head `a669cfb823b96b5e85e1c13f4cdb98d1d5cc1151`; all three malformed variants rejected with specific diagnostics; clean generated PE accepted; seven assertions passed. Artifact #15384751649 is 6,990 bytes, SHA-256 `660225a0ef0de2b8b15f91ba77d1898753586d3368f30fa2043dbe9c24a07271`.
- The same exact-head full workflow passed CA-2.2, CA-4.2, CA-4.4, H.4.0-B/C/D, E.1/E.2/E.3.1 and the original/Fix1 M1-M6 gates. Frozen Fix1 artifact #15382838709 reports 83/83; original replay artifact #15383013425 preserves 79/36/43/0. All generated-PE and evidence inventory entries matched their ZIP member hashes/sizes. No baseline or historical artifact changed.
- CA-4.4 is Windows-qualified in an isolated draft PR, not merged or baseline-authorized. CA-4.3 remains the separate pre-fix audit record. Overall audit is NOT COMPLETE; next is CA-4.5 relocation-block mutation audit, then directory arithmetic, .pdata/.xdata and unwind/handler structure, followed by CA-6 cross-component provenance.