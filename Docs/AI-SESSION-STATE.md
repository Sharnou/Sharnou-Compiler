# AI Session State - Sharnou Compiler

**Last updated:** 2027-01-02 Africa/Cairo
**Repository:** `Sharnou/Sharnou-Compiler`  
**Candidate branch:** `stage8c2-selfhost-bootstrap-20261229` (PR #287), originally stacked on `stage8c1-selfhost-codegen-pe-20261225` @ `b8c6b2a77fc280ea14ba7ccac4e2cb2421022a17`; **default branch:** `Sharnou-Compiler` (unchanged)  
**Purpose:** Latest durable status for every future AI-assisted compiler/Engine generation, debugging, testing, and repair session.

> This file is the live status snapshot, not a claim that the AI can monitor the repository in the background. Update it at the end of every completed AI work session.

## Current status at a glance

- **Accepted project direction:** self-contained Sharnou compiler, PE32+ linker, runtime/standard library, Engine, IDE, and Honour War for Windows x64.
- **User-reported completed history:** Milestones 1-6 passed on the user's Windows PC.
- **Current development focus:** Milestone 9B shader compiler integration on PR #287. The candidate is DEFER / NOT ACCEPTED; record-driven lowering, source-derived CBuffer metadata parity, full WARP shader execution, exact-head Windows qualification, and raw artifact audit remain blocking.
- **Persistent AI status tracker:** [GitHub issue #8](https://github.com/Sharnou/Sharnou-Compiler/issues/8); update its body and this file after every completed AI generation/repair session.
- **Actionable blockers:** [Issue #1 - Windows x64 ABI and R25-R4 provenance](https://github.com/Sharnou/Sharnou-Compiler/issues/1); [Issue #9 - frozen 83-case baseline](https://github.com/Sharnou/Sharnou-Compiler/issues/9); [Issue #10 - user-local Milestone 7A acceptance](https://github.com/Sharnou/Sharnou-Compiler/issues/10); [Issue #14 - autonomous SharnouDevAgent](https://github.com/Sharnou/Sharnou-Compiler/issues/14).
- **Milestone 7A repository implementation:** present on the `Sharnou-Compiler` branch; implementation commit `943d24d857b89b9b30a426c8fb4025c05413d6a8`.
- **Plan-map documentation commits:** `c403b4b725200000ba89944798a4bcca618c9885` (AI preflight), `5a5b2c89d0c0c0a4d85bb4111ecb145a83be7cb9` (master plan), `aeb086429bc98e5094bf4d881c02b9100e4cb893` (issue register), and `e47dd7d5634ed5ccc9302d2d59241790f6de3bdc` (README links). The current state file was subsequently updated to include GitHub issue numbers.
- **Milestone 7A Windows CI:** default run [46366900353](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46366900353) passed 23/23 on exact HEAD `66f44eaa354df93e373b02d81ccced002b3ec56a` (job `141674577333`); 8 positive runtime, 12 negative diagnostic, 3 instruction-presence checks. User-local acceptance remains NOT REPORTED.
- **Frozen 83-case repository baseline:** PR #6 head `9dfe1bc09685a6f7deb9d29b5192b1aae0686039` passes 83/83 in run [44700641397](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44700641397), and Stage 7A 23/23 in run [44700641419](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44700641419) on the same head. PR #6 is OPEN / UNMERGED and 15 ahead / 73 behind at audit start; the baseline is absent from default. The manifest's original-manifest verification flag is unsupported until the original `SHA256SUMS.txt` is independently checked.
- **Next action:** qualify the final documentation-bearing PR #287 HEAD through four exact-head Windows Server 2022 workflows and inspect raw artifacts. The source-derived CBuffer path is now partially implemented for scalar 32-bit fields, but AST-to-SSA lowering, general record-driven HLSL/SPIR-V, and full VS/PS plus CS WARP execution remain unimplemented; Stage3 cache-child execution also has an unresolved runtime failure. Keep Milestone 9B DEFER / NOT ACCEPTED and PR #287 OPEN / DRAFT / UNMERGED.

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

## Scheduled engineering update - 2026-11-29 - H.4.0-B audit and compiler regression reconciliation

Repository: Sharnou/Sharnou-Compiler. Default branch: Sharnou-Compiler. Starting default HEAD: 36b07383cb0ee1996298724202454eb8aec57d98. No compiler, verifier, test, fixture, build-script, runtime, Engine, or game source changes were made. This session made only the authorized status-document updates.

### Live repository and PR state

- Default branch HEAD at audit: 36b07383cb0ee1996298724202454eb8aec57d98.
- PR #6 remains OPEN / UNMERGED at 9dfe1bc09685a6f7deb9d29b5192b1aae0686039. Windows runs 44700641397 (83/83) and 44700641419 (Stage 7A 23/23) both concluded SUCCESS. These are PR-triggered runs; no merge or PR modification occurred.
- PR #5 remains OPEN / UNMERGED at 0b8dee87b699eabcaaac37f111686231fb29a82c. Run 44693097619 concluded SUCCESS: Stage 7A 23/23 and Stage 7B 32/32 (15 positive, 13 negative, 4 instruction checks). The branch is stale against default and is not accepted code.
- H.4.0-A PR #59 remains OPEN / DRAFT / UNMERGED at feec3c852de9127257008ffdda7ef9d5e0d0bfc1.
- H.4.0-B PR #60 remains OPEN / DRAFT / UNMERGED at 50f2503a6fb0c368b60b6c76ae99808cf16f129f, based on PR #59. No PR was modified or merged.

### Windows CI evidence

- Default Stage 7A run 46118916275: SUCCESS on exact default HEAD 36b07383cb0ee1996298724202454eb8aec57d98. The current test source declares 8 positive runtime cases, 12 negative diagnostic cases, and 3 instruction checks: 23/23.
- PR #6 run 44700641397: SUCCESS, frozen baseline 83/83 (Stage 2 25, Stage 4 20, PE verifier 4, Stage 5 25, Stage 6 9). PR #6 run 44700641419: SUCCESS, Stage 7A 23/23.
- PR #5 run 44693097619: SUCCESS, Stage 7A 23/23 and Stage 7B 32/32. It does not run the 83-case baseline.
- PR #60 exact-head push run 46233908168 and PR run 46233928116: both SUCCESS on 50f2503a6fb0c368b60b6c76ae99808cf16f129f. The PR job's H.1/H.2/H.3 and inherited DGA-GFX regressions passed: H.1 19/19, H.2 28/28, H.3 21/21, inherited DGA-GFX 198/198, total 266/266. The new stack-probe/unwind suite passed 6/6. The runtime ABI script passed seven named runtime checks and fifteen named instruction-byte checks; it does not print a formal aggregate total. Both generated test executables passed the scripts' explicit exit-code-zero and output checks.
- Generated test PE SHA-256 values printed by run 46233928116: StackProbeMultiPage.exe 31BC6BB69C8AA34727DEE49B55F63226DDC9D1E2D00F19AC1368AC528DC396B2; RuntimeABICalls.exe 093E0B2FA957641CE97C42356FE37D54793575E136F92A2EA4BC4DF853E12E6E. No workflow artifact was uploaded.
- H.4.0-B source blobs: Stage0/SharnouCompiler.ps1 e78ddf79a7ae121e71bf02f3d134f6a2892a24a2; Tools/SharnouPEVerify.ps1 6e49c6b34085338f45b00658f3d6365b3b3bd3bd; Test-StackProbeUnwind.ps1 b6bc7ce778a3fe2c57786e65479837e317563807; Test-RuntimeABI.ps1 83a090e86774dc4136a40569ef7917daeafbea76. These are Git blob identifiers, not SHA-256. The workflow did not print compiler/verifier source SHA-256 values.

### H.4.0-B static acceptance boundary

- The candidate generates and executes native x64 PE32+ test programs. The stack test exercises a greater-than-512-KiB frame, both UWOP_ALLOC_LARGE encodings, .pdata/.xdata, legal epilogue bytes, and verifier rejection of a truncated exception directory and unsupported unwind version.
- The verifier reports six PE sections, four imported DLLs and 25 imported APIs. This is the existing KERNEL32/USER32/D3D11/DXGI runtime import surface; it is not consumption of the H.1 Winsock/Schannel/Crypt32 manifest.
- Test-StackProbeUnwind.ps1 does not call RtlLookupFunctionEntry or RtlVirtualUnwind. OS unwind-walk qualification remains NOT RUN (H.4.0-D).
- Emit-Win64CallIat accepts stack-argument descriptors only. Existing imported-call sites still prepare RCX/RDX/R8/R9 manually and several still call Emit-CallIat directly. Signature-driven register-plus-stack marshalling remains NOT IMPLEMENTED (H.4.0-C).
- The runtime ABI fixture exercises 4, 5, 6 and 8 integer arguments, but does not exercise the 16-argument ceiling or 17-argument rejection. Add these boundary cases to the next ABI test tranche.
- The PR #60 workflow does not run Stage 7A or the frozen 83-case baseline on the same H.4.0-B head. H.4.0-F is therefore NOT RUN. H.4.0-E baseline provenance remains BLOCKED.

### Frozen M1-M6 provenance discrepancy found

PR #6 Tests/BaselineM6/manifest.json (blob bbf9a2beb87b84bb51261a28268247d96419424c) declares members_verified_against_original_sha256_manifest=true. Static review of Test-Milestone6Baseline.ps1 (blob 1bc252b197ba244ea9910ad67b4b8b3cd141138d) shows that it verifies the compressed payload hash and each restored member against the member.sha256 field embedded inside that payload. It does not open or parse the original SHA256SUMS.txt, does not compare restored members against that original manifest, and does not validate the boolean claim. The original archive and original SHA256SUMS.txt are not among PR #6's changed paths. Treat the true flag as unsupported until independently verified. The 83/83 run is valid execution evidence for the embedded payload, not proof of original archive/member provenance. The separate R25-R4 archive comparison remains NOT RUN. Issue #9 remains OPEN.

The baseline runner also creates a temporary adapted Stage 2 harness that moves the historical unsupported-if fixture from negative to positive because Stage 7A now implements if. The archived payload and original test script remain unchanged and the total remains 83, but the compatibility-adjusted run is not a byte-for-byte execution of the old Stage 2 expectations.

### Milestone 7B proposal review

- PR #5's existing 32-case suite lacks dynamic-variable-left AND/OR skip/evaluate runtime cases, explicit negative tests for Boolean function arguments and Boolean function returns, a three-level nested-loop case, and branch-displacement target decoding. Its current machine checks search for opcode byte patterns; they do not decode rel32 displacements and validate destinations.
- The compiler type-checks both logical operands. Runtime code generation emits a conditional branch before the right operand, so the reviewed code has a short-circuit lowering path.
- Get-ConstantValue evaluates the right operand when the left value is unknown. This is conservative because the right operand may be reached at runtime; simply skipping it would hide constant arithmetic errors on reachable paths. No short-circuit defect was proven by this review. Do not change this logic without a sound dataflow/constant-propagation proof.
- Proposed isolated 7B expansion: four dynamic-left runtime cases (AND/OR skipped and evaluated paths), two Boolean function ABI negative cases, one three-level nested-loop case; strengthen the four instruction checks to decode actual branch targets and verify the nested-return epilogue within its function range. Target suite: 39 cases (20 positive, 15 negative, 4 instruction checks). Combined acceptance target remains 83 + 23 + 39 = 145 on one exact Windows-tested commit. Preserve the 83 archived cases unchanged. No 7B source changes were made.

### Native SharnouDevAgent state

No complete SharnouDevAgent.exe was generated. The workflow generated only compiler test executables. No native local inference runtime, persistent AI worker, checkpoint/recovery loop, Windows-host deployment, or restart proof exists. Model readiness remains BLOCKED; model-facing process execution remains DISABLED.

### Evidence classification and next bounded work

- WINDOWS CI PASS: 46118916275 (default Stage 7A 23/23); 44700641397 (PR #6 baseline 83/83); 44700641419 (PR #6 Stage 7A 23/23); 44693097619 (PR #5 Stage 7A 23/23 plus 7B 32/32); 46233908168 and 46233928116 (PR #60 H.1-H.3/inherited 266/266, stack 6/6, runtime ABI named checks all pass).
- REPOSITORY PRESENT / STATIC REVIEWED: current Stage 7A test inventory, PR #6 baseline manifest/runner, PR #5 compiler/test implementation, PR #60 compiler/verifier/tests/workflow, H.4.0 reconciliation document, renderer roadmap and linked issues.
- NOT RUN: Windows OS RtlVirtualUnwind walk, H.4.0 same-head 83+23+266+ABI qualification, original M1-M6 manifest provenance, R25-R4 file comparison, 7B expanded 39-case suite, native agent deployment/restart.
- BLOCKED: H.4.0-C signature-driven import marshalling; H.4.0-D OS unwind; H.4.0-E baseline provenance; H.4.0-F combined same-head qualification; native agent runtime.
- Next DevAgent increment: prepare H.4.0-C signature-driven Win64 imported-call lowering on an isolated child branch after H.4.0-B review; do not merge PR #60 automatically.
- Next compiler increment: keep 7B as a bounded proposal/isolated patch plan until baseline provenance and ABI prerequisites are resolved and implementation authorization is explicit.

## Scheduled audit update - 2026-11-30 08:20 Africa/Cairo

Repository: `Sharnou/Sharnou-Compiler`. Default branch: `Sharnou-Compiler`. Starting HEAD: `0a1f8c3ad0f989d7ad0e90c50479d87f27135944`. The latest code-bearing commit used by the default Stage 7A workflow was `36b07383cb0ee1996298724202454eb8aec57d98`; the later `ebcf1495040df582f42507e13e0805a086b716aa` and `0a1f8c3ad0f989d7ad0e90c50479d87f27135944` commits changed status documentation only.

### Milestone 7A and frozen M1-M6 audit

- Current default and PR #6 have identical Git blobs for `Stage0/SharnouCompiler.ps1` (`ee01ef77b068df5d149934fbf463c43b34c54bf3`), `Tools/SharnouPEVerify.ps1` (`3606b57920043882a2277ad41fd0e0578156944a`), `Tests/Test-Stage7A.ps1` (`80d8df1c9a6da7c8fb6f2b414c2929f07ba44804`) and `.github/workflows/stage7a-control-flow.yml` (`2b982f0165495854b52d346637e457932a5b0271`).
- Default Stage 7A run [46118916275](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46118916275), job `windows-stage7a` / `140898846246`: SUCCESS, 23 passed, 0 failed, 23 total (8 positive runtime, 12 negative diagnostics, 3 instruction checks). It ran on code-bearing commit `36b07383cb0ee1996298724202454eb8aec57d98`; the current HEAD is documentation-only ahead. The log does not expose a separate process exit-code line.
- PR #6 remains OPEN / UNMERGED on `automation/restore-m6-83-regression`, head `9dfe1bc09685a6f7deb9d29b5192b1aae0686039`. Its exact-head run [44700641397](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44700641397), job `windows-m6-83` / `136468493547`: SUCCESS, 83/83 (Stage 2 25/25, Stage 4 20/20, PE verifier 4/4, Stage 5 25/25, Stage 6 9/9). Run [44700641419](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44700641419), job `windows-stage7a` / `136468505598`: SUCCESS, Stage 7A 23/23. Thus the 83-case and 7A suites have both passed on the same PR #6 head, in separate Windows jobs.
- The baseline run printed compiler SHA-256 `f1cb1ea2920c62c781f317b52ba281c2a7df72f626638a4aab71ff8d2dd47ead` and verifier SHA-256 `8efec55da3a1614f30272227f8d8158710337cb06148fb7f98b8fa2ff013a3de`. The corresponding Git blobs are identical on current default and PR #6. The 83-case workflow reports suite totals, not a global positive/negative split.
- The baseline is still absent from default: fetching `Tests/BaselineM6/manifest.json` from `Sharnou-Compiler` returns 404. PR #6 changes only five paths and does not contain the original ZIP or `SHA256SUMS.txt`.
- Provenance blocker remains: manifest blob `bbf9a2beb87b84bb51261a28268247d96419424c` says `members_verified_against_original_sha256_manifest=true`, but runner blob `1bc252b197ba244ea9910ad67b4b8b3cd141138d` verifies the compressed bundle hash and member hashes embedded inside that bundle; it never reads or compares the original SHA256SUMS manifest. The 83/83 result is valid payload-execution evidence, not independent original-archive provenance. The runner also adapts the legacy Stage 2 `if` negative into a positive compatibility case; archived payload/script remain unchanged, but this is not a byte-for-byte replay of the original Stage 2 expectations. Keep issue #9 OPEN.
- Static 7A review: parser enforces integer conditions, lexical block scopes and top-level-only function returns; comparison lowering uses CMP, signed SETcc and MOVZX; if/while use TEST, JZ/JMP rel32 fixups with signed-32-bit range and unresolved-label checks. The 3 machine-code tests only search for opcode byte patterns; they do not decode rel32 targets. The current prologue subtracts the full frame size without a page-by-page stack probe, and the default PE layout has no .pdata/.xdata unwind records. These remain ABI risks in issue #1, not newly reproduced runtime failures.

### 7B and native DevAgent disposition

- PR #5 remains OPEN / UNMERGED at `0b8dee87b699eabcaaac37f111686231fb29a82c`; historical run [44693097619](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44693097619) passed Stage 7A 23/23 and its Stage 7B suite 32/32 (15 positive, 13 negative, 4 instruction checks). It is not an accepted implementation. The bounded proposal remains a 39-case 7B suite (20 positive, 15 negative, 4 instruction checks): add dynamic-left AND/OR skipped/evaluated runtime cases, Boolean function argument/return negative cases, a three-level nested-loop case, and decode branch targets rather than pattern-scan bytes. The combined gate is 83 + 23 + 39 = 145 on one exact Windows-tested commit; preserve the archived 83 cases unchanged.
- PR #7 remains DRAFT / OPEN at `ac3849800412b1208acb540ef090ffb3ac0455ca`; run [44758761226](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44758761226) succeeded for the native test-orchestrator workflow. This is not an AI source-generating agent. PR #18 remains DRAFT / OPEN as a process-broker candidate; it is not a complete agent.
- No complete Sharnou-compiled `SharnouDevAgent.exe`, local in-process inference runtime, persistent AI worker/checkpoint/recovery, Windows-host deployment or restart proof is established. Model-facing process execution remains DISABLED.

### Session disposition

- Changed paths: this status file only; **no compiler, verifier, test, fixture, build-script, runtime, Engine, IDE or game source changes**. No PR was modified/merged and no workflow was dispatched.
- Evidence: WINDOWS CI PASS (46118916275: 7A 23/23; 44700641397: baseline 83/83; 44700641419: 7A 23/23 on PR #6; 44693097619: historical 7A 23/23 and 7B 32/32); REPOSITORY PRESENT / STATIC REVIEWED (7A source/tests and PR #6 baseline runner/manifest); BLOCKED (baseline original-manifest provenance and default integration; full ABI acceptance; native AI agent).
- Next bounded compiler task: keep 7B at proposal/isolated patch-plan level and prepare the 39-case expansion; do not write compiler source or accept PR #5 until baseline provenance and ABI gates are resolved and the exact-head combined 145-case gate is available.


## Scheduled compiler and native DevAgent audit - 2026-12-01 08:19 Africa/Cairo

### Repository and branch evidence

- Repository: `Sharnou/Sharnou-Compiler`; default branch: `Sharnou-Compiler`.
- Default HEAD at audit start: `66f44eaa354df93e373b02d81ccced002b3ec56a`.
- The only default-branch commit made during this status update before this file was `fdff3cb406b6244349e069bdc03651e8cc87363e`, changing `Docs/AI-ISSUE-REGISTER.md` only. This session-state update is also status-only; its resulting commit SHA is recorded in GitHub issue #8.
- Changed paths for this session: `Docs/AI-ISSUE-REGISTER.md` and `Docs/AI-SESSION-STATE.md` only. **No compiler, verifier, test, fixture, workflow, build-script, runtime, Engine, IDE, or game source changes.** No PR was created/modified/merged/rebased; no workflow was dispatched.

### Milestone 7A and frozen M1-M6 baseline

- Current default Stage 7A run [46366900353](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46366900353), job `windows-stage7a` / `141674577333`: SUCCESS on exact default HEAD `66f44eaa354df93e373b02d81ccced002b3ec56a`; 23 passed, 0 failed, 23 total (8 positive runtime, 12 negative diagnostics, 3 instruction-presence checks). The log does not print a separate numeric process exit code.
- PR #6 remains OPEN / UNMERGED at `9dfe1bc09685a6f7deb9d29b5192b1aae0686039`; compare at audit start was DIVERGED, 15 ahead / 73 behind. Exact-head run [44700641397](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44700641397), job `windows-m6-83` / `136468493547`: SUCCESS, 83/83 (Stage 2 25/25, Stage 4 20/20, PE verifier 4/4, Stage 5 25/25, Stage 6 9/9). Run [44700641419](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44700641419), job `windows-stage7a` / `136468505598`: SUCCESS, 23/23 on the same PR #6 head. The baseline log does not publish a total positive/negative split or a separate numeric process exit code.
- Default and PR #6 Git blobs are identical for Stage0 compiler `ee01ef77b068df5d149934fbf463c43b34c54bf3`, PE verifier `3606b57920043882a2277ad41fd0e0578156944a`, Stage 7A test `80d8df1c9a6da7c8fb6f2b414c2929f07ba44804`, and Stage 7A workflow `2b982f0165495854b52d346637e457932a5b0271`. The PR #6 Windows log recorded compiler SHA-256 `f1cb1ea2920c62c781f317b52ba281c2a7df72f626638a4aab71ff8d2dd47ead` and verifier SHA-256 `8efec55da3a1614f30272227f8d8158710337cb06148fb7f98b8fa2ff013a3de`; these apply to current default because the file blobs are identical.
- PR #6 adds five baseline paths; `Tests/BaselineM6/manifest.json` is absent from default (404). Its manifest blob `bbf9a2beb87b84bb51261a28268247d96419424c` claims `members_verified_against_original_sha256_manifest: true`, but runner blob `1bc252b197ba244ea9910ad67b4b8b3cd141138d` verifies the compressed payload and member hashes embedded inside that payload; it never opens/compares the original `SHA256SUMS.txt`. The original ZIP and original manifest are not among the PR's five changed paths. A temporary Stage 2 adapter changes the legacy unsupported-`if` case to a positive compatibility case; archived source/script remain unchanged. The 83/83 result is valid payload-execution evidence, not independent original-archive provenance. The R25-R4 archive comparison remains NOT RUN; keep issue #9 OPEN.
- Static 7A review: parser supports integer conditions, scoped blocks and top-level-only returns; comparisons lower through CMP/signed SETcc/MOVZX; control flow uses TEST and near JZ/JMP rel32 fixups. The three instruction tests check byte-pattern presence and do not independently decode rel32 targets. This is a test-strengthening opportunity, not a reproduced runtime defect. Keep issue #10 open because separate user-local 7A acceptance is NOT REPORTED.

### Milestone 7B proposal audit

- Scope 7B-7E is user-approved in plan section 12. This is scope approval only; no source write, workflow dispatch, PR modification, or merge is authorized by this run.
- PR #5 remains OPEN / UNMERGED at `0b8dee87b699eabcaaac37f111686231fb29a82c`, 2 ahead / 73 behind and diverged. Run [44693097619](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44693097619), job `136143353548`: SUCCESS; Stage 7A 23/23 and Stage 7B 32/32 (15 positive, 13 negative, 4 instruction checks). It did not run the 83-case baseline.
- PR #5 adds Boolean literals/typing, logical precedence and short-circuit branches, loop-scoped break/continue targets, and nested integer returns. Static review confirms the emitter pushes/pops innermost loop targets and emits conditional branches before the logical RHS. `Get-ConstantValue` evaluates the RHS when the left is dynamic because that RHS may be reached at runtime; constant-left false-AND/true-OR returns without evaluating an unreachable RHS. **No short-circuit defect was proven; do not “fix” this conservatism without a sound reachability/dataflow argument.**
- Current 7B gaps: four dynamic-variable-left AND/OR skip/evaluate cases; explicit Boolean function argument and return rejection while the function ABI is integer-only; one three-level nested-loop target case; and rel32 branch-target decoding instead of opcode-presence scans. The existing PR #5 test runner also deletes `Build/Stage7BTests` at startup; an accepted patch should use a unique isolated temporary workspace or prove cleanup ownership.
- Proposed expanded Stage 7B suite: 39 cases (20 positive, 15 negative, 4 instruction/target checks). Combined exact-head acceptance: 83 baseline + 23 Stage 7A + 39 Stage 7B = **145 result records**. Keep original archived 83-case files byte-for-byte unchanged. Do not merge/copy stale PR #5 automatically; any future implementation must use a fresh isolated branch and one same-head Windows gate.

### Native SharnouDevAgent state

- PR #7 remains OPEN / DRAFT / UNMERGED at `ac3849800412b1208acb540ef090ffb3ac0455ca`, 9 ahead / 73 behind. Exact-head Windows run [44758761226](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44758761226), job `windows-stage7a` / `136467612083`: SUCCESS. It built and verified `Build/Stage7A/SharnouDevAgent.exe`, SHA-256 `9F128ED96972858B13C763B4324813B3D6A1970737F2403C10C70717CE947341`; process exit code 0; uploaded artifact 14654214120, ZIP SHA-256 `94a10a4ac3cb48f09c70497f2f9b6f63c46d8eaf183ed987e5a97d39d6aec8d1`.
- That executable is a native test orchestrator only: it checks workspace files, tests child exit-code propagation, and launches the Stage 7A PowerShell suite. It explicitly reports `Self-hosted native SharnouCompiler.exe: NOT YET IMPLEMENTED`. It is not an AI source-generating agent. Its raw-command/unbounded-wait process interface is not approved for model-directed execution.
- PR #18 current head is `ffd6dc9bd7ea086d01d79d89b7675629e41f6ada`, OPEN / DRAFT / UNMERGED, 203 ahead / 18 behind. The earlier broker/ABI Windows runs in its history belong to earlier heads, not this current head. The broker is not security-accepted.
- No complete Sharnou-compiled autonomous AI agent, local in-process inference runtime, persistent worker, checkpoint/recovery, Windows-host deployment, or restart proof exists. Model-facing process execution remains DISABLED. Issue #14 remains OPEN.
- Parallel PE-verifier hardening: PR #107, #109, and #111 remain OPEN / DRAFT; PR #111 head `12cd5d4e4390164dc31414cf2873be4de56dd639` has latest Windows runs [46542592881](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46542592881) and [46542597134](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46542597134), both SUCCESS. This separate CA-4.9.2 chain was not modified here.

### Evidence classification and next bounded work

- **WINDOWS CI PASS:** 46366900353 (default 7A 23/23); 44700641397 (PR #6 baseline 83/83); 44700641419 (PR #6 7A 23/23); 44693097619 (PR #5 7A 23/23 + 7B 32/32); 44758761226 (PR #7 native test orchestrator build/run, exit 0); 46542592881 and 46542597134 (PR #111 CA-4.9.2 jobs).
- **REPOSITORY PRESENT / STATIC REVIEWED:** default Stage0/verifier/7A tests, PR #6 manifest/runner, PR #5 7B source/tests, PR #7 native orchestrator source/tests, DevAgent architecture and current issue/PR state.
- **USER-REPORTED WINDOWS PASS:** historical M1-M6 report only; no separate user-local 7A result was supplied.
- **NOT RUN:** original SHA256SUMS independent comparison, R25-R4 file-by-file comparison, expanded 39-case 7B suite, same-head 145-result gate, OS `RtlVirtualUnwind` walk, user-local 7A retest, native local inference, persistent agent recovery/deployment/restart.
- **BLOCKED:** baseline integration/provenance, complete ABI acceptance, 7B same-head expanded acceptance, and full autonomous DevAgent.
- Next compiler dependency: obtain/verify the original M1-M6 archive and `SHA256SUMS.txt` provenance; then, only with explicit write/dispatch authorization, prepare a fresh isolated baseline candidate from current default and run 83 + 23 on one exact head. After baseline and ABI gates, implement the 39-case 7B expansion on a fresh branch and require the 145-result same-head gate.
- Next DevAgent dependency: retain PR #7 as a historical test orchestrator only; inspect existing DGA campaign work before any new implementation, then follow the approved deterministic schema/DAG and durable-journal/recovery milestones. Do not enable model-facing execution.



## Scheduled evidence update - 2026-12-02 08:43 Africa/Cairo

### Repository and branch identity
- Repository: `Sharnou/Sharnou-Compiler`.
- Audited default branch: `Sharnou-Compiler`, HEAD `4b0a4c235622cde49216309138b97360b7d056f8`. The current branch tip before this status update was `1ae009579d54d882208436f1226165bc2d4ec91f` (the preceding status-only issue-register commit). The audit base is four commits ahead of code-tested HEAD `66f44eaa354df93e373b02d81ccced002b3ec56a`; comparison shows only `Docs/AI-ISSUE-REGISTER.md` and `Docs/AI-SESSION-STATE.md` changed across those four commits, with no compiler/test/fixture/build changes.
- Status-only commit already created this run: `1ae009579d54d882208436f1226165bc2d4ec91f`, changing only `Docs/AI-ISSUE-REGISTER.md`. This session-state update is the second permitted status-only documentation write.
- No compiler source, test, fixture, build script, Engine or Honour War path changed. No workflow was dispatched. No native compiler or agent was built or executed by this scheduled review.

### Current source identities
- `Stage0/SharnouCompiler.ps1`: Git blob `ee01ef77b068df5d149934fbf463c43b34c54bf3`; Windows baseline-run SHA-256 `f1cb1ea2920c62c781f317b52ba281c2a7df72f626638a4aab71ff8d2dd47ead`.
- `Tools/SharnouPEVerify.ps1`: Git blob `3606b57920043882a2277ad41fd0e0578156944a`; Windows baseline-run SHA-256 `8efec55da3a1614f30272227f8d8158710337cb06148fb7f98b8fa2ff013a3de`.
- `Tests/Test-Stage7A.ps1`: Git blob `80d8df1c9a6da7c8fb6f2b414c2929f07ba44804`.
- `.github/workflows/stage7a-control-flow.yml`: Git blob `2b982f0165495854b52d346637e457932a5b0271`.
- PR #6 baseline manifest blob `bbf9a2beb87b84bb51261a28268247d96419424c`, runner blob `1bc252b197ba244ea9910ad67b4b8b3cd141138d`, workflow blob `c6a27e24a7d0bad9eaf554bb59c1d81e0f865c47`; these baseline files and `StdLib/Graphics.sharnou` remain absent from default.

### PR and issue state
- PR #6: OPEN / UNMERGED, branch `automation/restore-m6-83-regression`, head `9dfe1bc09685a6f7deb9d29b5192b1aae0686039`, DIVERGED 15 ahead / 77 behind current default. Do not merge or rebase.
- PR #5: OPEN / UNMERGED, branch `automation/milestone-7b-boolean-loop-return`, head `0b8dee87b699eabcaaac37f111686231fb29a82c`, DIVERGED 2 ahead / 77 behind. It is stale and does not include the 83-case gate.
- PR #7: OPEN / DRAFT, head `ac3849800412b1208acb540ef090ffb3ac0455ca`, 9 ahead / 77 behind. It is a native test orchestrator, not an AI source-generating agent.
- PR #18: OPEN / DRAFT, head `ffd6dc9bd7ea086d01d79d89b7675629e41f6ada`, 203 ahead / 22 behind; no current-head security acceptance is claimed.
- PR #122: OPEN / DRAFT, head `63e56aafc433e291a5432798a722f9e9263a0a1c`, a separate stacked candidate branch. Its Windows evidence is not default-branch acceptance.
- Issues #1, #9, #10, #14, #58, #68, #71 and #74 remain OPEN. Issue #8 is the live session tracker.

### Windows workflow evidence and test accounting
- Default Stage 7A run `46366900353`, job `windows-stage7a` / `141674577333`: SUCCESS, 23 passed / 0 failed. Exact tested code HEAD `66f44eaa354df93e373b02d81ccced002b3ec56a`; current default tip is documentation-only relative to that tested head. Commit-run lookup for the current docs tip returned no push-run entry, so no exact run on the current docs tip is claimed.
- PR #6 baseline run `44700641397`, job `windows-m6-83` / `136468493547`: SUCCESS, 83/83 (Stage 2 25/25; Stage 4 20/20; PE verifier 4/4; Stage 5 25/25; Stage 6 9/9). The runner does not emit a formal positive/negative aggregate; existing case-intent inventory is 36 positive / 47 negative, not a manifest field.
- PR #6 Stage 7A run `44700641419`, job `windows-stage7a` / `136468505598`: SUCCESS, 23/23 on the same PR head as the 83-case run.
- PR #5 run `44693097619`, job `windows-stage7a` / `136143353548`: SUCCESS, Stage 7A 23/23 and Stage 7B 32/32. Stage 7B inventory: 15 positive, 13 negative, 4 instruction-presence checks.
- PR #7 run `44758761226`, job `windows-stage7a` / `136467612083`: SUCCESS. The native test orchestrator was built, PE-verified, executed with process exit code 0, and uploaded as artifact 14654214120 (ZIP SHA-256 `94a10a4ac3cb48f09c70497f2f9b6f63c46d8eaf183ed987e5a97d39d6aec8d1`). Executable SHA-256 `9F128ED96972858B13C763B4324813B3D6A1970737F2403C10C70717CE947341`. Its output explicitly says the self-hosted native SharnouCompiler.exe is not implemented.
- PR #122 run `46655599487`, job `ip-pinned-https` / `142671061339`: SUCCESS. DGA-GFX 0.5A-G passed 119/119; 0.5H.1 19/19, H.2 28/28 and H.3 21/21, for 187/187 candidate regression assertions. H.4.0-B stack-probe/unwind passed 6/6; runtime ABI result PASS; H.4.0-C typed ABI planner passed 59/59 and signature-driven/native imported Win64 call marshalling both reported PASS; H.4.0-D.1 36/36, D.2 11/11, D.3 18/18, D.4 11/11 and D.5 11/11 (87/87). These results are candidate-branch evidence only.

### Original archive, historical failure and Fix1 candidate
- On PR #122 run `46655599487`, H.4.0-E.2 Windows PowerShell 5.1 archive audit passed: original M1-M6 archive 95,939 bytes / 126 of 126 files; original sidecar 125/125; R25-R4 611/611; comparison DIFFERENT (126 common, 111 identical, 15 changed, 0 M1-M6-only, 485 R25-R4-only).
- The exact original archived compiler/verifier replay intentionally reproduced the historical failure: 79 executed, 36 passed, 43 failed, 0 skipped; process exit 1. The original M6 import-table failure remains FAILED_PRESERVED. Four PE-verifier cases were blocked by the original compiler's Hello prerequisite failure.
- The isolated E.3.2 Fix1 candidate replay passed 83/83 (25 + 20 + 4 + 25 + 9), zero failures/skips. E.3.3 then reported QUALIFIED_CANDIDATE: 41 compiler-produced PE images independently verified, 400 direct IAT call sites mapped, 3 Windows loader probes passed. Fix1 source SHA-256 `3fc07abc876686820569a30b078a57dc34638a505a9df8f2232114ad07cd9d13`; transform module SHA-256 `f3405c791f08881b0f59a342f097f58ae883c2c598ef14f435415b96a026304b`; artifact 15491574939, ZIP SHA-256 `a977485b61a99fdb7d538b0bf51e73e29205806ee5a62564eaf0d96f36c36125`.
- E.3.3 explicitly preserves `promotion_authorized=false`, `baseline_replacement_authorized=false`, and DevAgent readiness BLOCKED. E.4 historical M6/Fix1 adjudication and owner baseline selection remain open. PR #6's own runner still does not independently read the original sidecar, so its 83/83 payload result is not upgraded into original-toolchain or baseline-promotion acceptance.

### Stage 7A audit and bounded 7B proposal
- Stage 7A source review found no demonstrated control-flow defect. The current suite has 8 positive runtime cases, 12 negative diagnostics and 3 instruction-presence checks (23/23). The machine checks do not decode rel32 destinations; this is a test-strengthening opportunity, not a reproduced defect. No user-local Stage 7A PASS has been reported.
- PR #5's 32/32 is not acceptance. Retain the proposed 39-case Stage 7B suite (20 positive, 15 negative, 4 instruction checks) and same-head 145-result gate (83 + 23 + 39). Add dynamic-variable-left AND/OR side-effect skip/evaluate cases, Boolean function argument/return rejection, three-level nested-loop targeting and rel32 destination validation. Use a unique temporary workspace; do not repeat PR #5's broad deletion of `Build/Stage7BTests`.
- The unknown-left constant evaluator conservatively inspects the RHS because it may be reached at runtime. No runtime short-circuit bug was demonstrated.

### Native agent status, blockers and next task
- Native test orchestrator: WINDOWS CI PASS on open PR #7 only. Full SharnouDevAgent remains NOT IMPLEMENTED / NOT DEPLOYED: no qualified Sharnou-compiled local inference runtime, tokenizer/tokenizer-config revision-pinned hashes remain pending, no durable worker/checkpoint/restart recovery, no accepted model-facing broker, no Windows-host deployment or restart proof. Keep model-facing process execution DISABLED.
- Classifications: Stage 7A and the PR #6 payload are WINDOWS CI PASS on their exact historical heads; original M1-M6 failure is WINDOWS CI PASS as a reproduced/preserved failure; Fix1 is WINDOWS CI PASS / QUALIFIED_CANDIDATE; source review is REPOSITORY PRESENT / STATIC REVIEWED; user-local Stage 7A acceptance is NOT REPORTED; baseline promotion and full DevAgent readiness are BLOCKED.
- Next bounded task: owner-controlled E.4 adjudication of the preserved original M6 failure versus the isolated Fix1 candidate, then a separately authorized same-head 83 + 23 + 39 qualification. Until the owner authorizes implementation writes and workflow dispatch, Stage 7B remains proposal-only.


## Scheduled evidence update - 2026-12-03 08:42 Africa/Cairo

- Repository: Sharnou/Sharnou-Compiler; default branch: Sharnou-Compiler; audited HEAD: 0204cdb41d9b5c05e8cb413c9b36c843b21d9d24. This HEAD is confirmed by the Windows checkout log for run 46828885142.
- PRs #4, #5, #6, #7, #16, #17, #18 and #122 remain OPEN / UNMERGED. PR #7 and #18 are drafts; PR #122 is a separate draft candidate. PR #6 remains the frozen-baseline restoration candidate; PR #5 remains a stale 7B proposal. No PR state was changed.
- Changed paths: no compiler/source/test/fixture/build/runtime/Engine/game changes. This run persists status only in Docs/AI-SESSION-STATE.md and Docs/AI-ISSUE-REGISTER.md; no implementation changes.
- Latest default-branch push workflow: run 46828885142, job windows-stage7a / 143280723568, conclusion FAILURE. Windows Server 2025 checked out exact HEAD 0204cdb41d9b5c05e8cb413c9b36c843b21d9d24. Step 3 Verify source encoding failed before compiler tests; Stage 7A step was SKIPPED. The legacy inline check rejects every byte >127 and failed on Docs/AI-SESSION-STATE.md. This is a repository-policy/workflow mismatch, not a compiler test failure. Exit code 1; compiler tests NOT RUN (0 executed, 0 passed, 0 failed).
- AI_START_HERE.md permits valid UTF-8 without BOM. The current default workflow's inline ASCII-only scan conflicts with that policy and scans Markdown documentation. A previously recorded feature-branch validator repair is not present on this default workflow head. No workflow modification was made because default-branch workflow changes are outside the status-only exception.
- Prior code-bearing evidence remains unchanged: Stage 7A run 46366900353 SUCCESS, 23/23 on code HEAD 66f44eaa354df93e373b02d81ccced002b3ec56a; PR #6 runs 44700641397 SUCCESS 83/83 and 44700641419 SUCCESS 23/23 on PR #6 head 9dfe1bc09685a6f7deb9d29b5192b1aae0686039. PR #5 run 44693097619 SUCCESS, Stage 7A 23/23 and Stage 7B 32/32; not a same-head 83-case gate. PR #7 run 44758761226 SUCCESS, native test orchestrator exit 0; not an autonomous AI agent. PR #122 run 46655599487 SUCCESS on candidate head 63e56aafc433e291a5432798a722f9e9263a0a1c; DGA/ABI/archive/Fix1 results remain candidate-only.
- Test totals for this run: positive 0, negative 0; Stage 7A NOT RUN due to encoding gate. The failed encoding scan is not counted as a compiler negative test.
- Compiler and PE verifier source hashes: no new runtime SHA-256 captured this run. Native SharnouCompiler.exe NOT BUILT / NOT RUN. Native test orchestrator exists only on PR #7 with prior Windows evidence. Full autonomous SharnouDevAgent NOT IMPLEMENTED / NOT DEPLOYED; persistent worker/checkpoint/recovery, qualified local inference/tokenizer, accepted broker, and Windows restart proof remain blockers.
- Evidence classification: WINDOWS CI PASS for historical exact-head runs cited above; BLOCKED for current default workflow because the encoding gate prevents Stage 7A execution; REPOSITORY PRESENT / STATIC REVIEWED for current documents/PR metadata; NOT RUN for current-head compiler tests and native agent deployment.
- Next bounded task: prepare an isolated workflow-only repair proposal using strict UTF-8/no-BOM validation, without changing default branch. Retain H.4.0-E.4 owner adjudication as the dependency for Fix1/baseline promotion; keep 7B proposal-only until the same-head 145-result gate is authorized and feasible.


## Manual session update - 2026-12-03 11:16 Africa/Cairo - output-qualified milestone governance

- Repository: Sharnou/Sharnou-Compiler. Default branch: Sharnou-Compiler. Starting HEAD for this session: c2f32c660e0427f9457f6283d470c426b2d32143. A plan-only status commit was made at de363b657990843e2561e0deeace8ad97f954742; current branch HEAD before this session-state append: de363b657990843e2561e0deeace8ad97f954742.
- User governance instruction: do not choose, prefer, recommend, approve, accept, promote, or advance any milestone/candidate until its actual output has been obtained, inspected, and qualified against explicit acceptance criteria. Candidate comparisons are prohibited until each candidate being compared has its own applicable output qualification. Missing, stale, partial, skipped, inconclusive, or inaccessible evidence leaves the decision UNDECIDED / NOT QUALIFIED or BLOCKED.
- Updated Docs/AI-DEVELOPMENT-PLAN.md with mandatory Section 0. It requires exact source/commit/toolchain/artifact identity; inspection of actual outputs; requirement-to-check mapping; exact-head Windows execution evidence; artifact integrity; runtime proof where applicable; explicit treatment of failed/skipped/inconclusive checks; and separation of product-scope authorization, source-write authorization, workflow-dispatch authorization, technical qualification, owner acceptance, merge, and promotion. Historical USER-APPROVED scope means desired product scope only, not implementation selection or output qualification.
- Changed paths in this session: Docs/AI-DEVELOPMENT-PLAN.md and Docs/AI-SESSION-STATE.md only, plus the permitted GitHub issue #8 status record. No compiler, verifier, tests, fixtures, workflow, build script, runtime, Engine, IDE, or game source changes. No PR created/modified/merged; no branch or history rewrite; no workflow dispatch.
- Latest default-branch Windows push run observed before this session's documentation append: 47052272376, exact head c2f32c660e0427f9457f6283d470c426b2d32143, job windows-stage7a / 144066889244, FAILURE. Step 3 "Verify source encoding" failed because the workflow rejects bytes above 0x7F in Docs/AI-SESSION-STATE.md; step 4 compiler control-flow tests was SKIPPED. Process exit 1. Compiler positives: 0; negatives: 0; compiler tests executed: 0. This is a workflow encoding-policy failure, not a compiler failure. No new compiler test result is claimed for the plan/session documentation commits.
- Historical evidence retained separately: default Stage 7A run 46366900353 SUCCESS 23/23 on its exact historical code head; PR #6 run 44700641397 SUCCESS 83/83 and run 44700641419 SUCCESS 23/23 on PR #6's exact historical head; PR #5 run 44693097619 SUCCESS with Stage 7A 23/23 and Stage 7B 32/32 but no same-head 83-case gate; PR #7 run 44758761226 SUCCESS for a native test orchestrator only. None of those older runs qualifies a new milestone by itself.
- Candidate-only evidence: PR #128 remains OPEN / DRAFT / UNMERGED at 44d9bb9934602ea6f85e7846c0b81bb618cace50. Its latest recorded Windows push run 47070432469 succeeded on that exact candidate head (R2.6 170/170; R2.7.1-R2.7.8 144/144; encoding 5/5; repository UTF-8/no-BOM 81/81; Stage 7A 23/23). This qualifies only the recorded candidate test scope; it does not establish decoder implementation, corpus freeze, native physical-read proof, or overall E.3.6.2 acceptance. No owner approval is claimed.
- PR state rechecked: #4 OPEN at c80828005c069956dca4ab3b045adc8afcce397b; #5 OPEN at 0b8dee87b699eabcaaac37f111686231fb29a82c; #6 OPEN at 9dfe1bc09685a6f7deb9d29b5192b1aae0686039; #7 OPEN / DRAFT at ac3849800412b1208acb540ef090ffb3ac0455ca; #18 OPEN / DRAFT at ffd6dc9bd7ea086d01d79d89b7675629e41f6ada; #122 OPEN / DRAFT at 63e56aafc433e291a5432798a722f9e9263a0a1c; #128 OPEN / DRAFT at 44d9bb9934602ea6f85e7846c0b81bb618cace50. No PR is approved or merged by this session.
- Native agent status: PR #7's previously qualified executable is a test orchestrator, not a source-generating autonomous agent. No native SharnouCompiler.exe build, autonomous agent build/deployment, persistent worker/checkpoint recovery, or restart/runtime proof occurred in this session. Full native SharnouDevAgent remains NOT IMPLEMENTED / NOT DEPLOYED / BLOCKED.
- Evidence classifications: REPOSITORY PRESENT / STATIC REVIEWED for the fetched governing documents and PR metadata; WINDOWS CI PASS only for the exact historical/candidate runs listed above; BLOCKED for the latest default-branch workflow; NOT RUN for compiler tests on the current documentation head and for native compiler/agent build/runtime.
- Milestone decision: NONE selected, ranked, approved, accepted, promoted, or advanced in this session. This session changes governance only; it does not select a next engineering milestone. Continue evidence collection only under already-authorized scope and do not infer a successor milestone.


### Documentation-commit workflow results - 2026-12-03 11:16 Africa/Cairo

- Plan-only commit de363b657990843e2561e0deeace8ad97f954742 triggered Windows push run 47074722804, job windows-stage7a / 144142859310: FAILURE. "Verify source encoding" failed; "Run native compiler control-flow tests" SKIPPED. The compiler suite did not execute. This is the already-known ASCII-only workflow validator rejecting valid UTF-8 documentation, not a compiler failure.
- Session-state commit 6291962223944ff236d3b2f0f7bb072eab9d3c4f triggered Windows push run 47074794597, job windows-stage7a / 144143106799: FAILURE with the same encoding-step failure and compiler-test step SKIPPED. Process exit code 1; compiler positives 0, negatives 0, compiler tests executed 0.
- Both runs are bound to their exact commit heads. No compiler implementation or test result is inferred from either run. The workflow encoding defect remains BLOCKED and was not modified under this governance-only task.
- The following session-state persistence commit uses the GitHub Actions skip directive because the same unchanged validator has twice failed before tests; this prevents knowingly triggering a third redundant workflow run. Therefore that persistence commit has no Windows CI result and is classified NOT RUN for CI.
- Current default branch HEAD before this final persistence append: 6291962223944ff236d3b2f0f7bb072eab9d3c4f. Governance update only; no milestone selected or approved.


## Scheduled engineering status - 2026-12-04 08:18 Africa/Cairo

### Live repository audit
- Compiler default branch: `Sharnou-Compiler`; HEAD `77f0f069fd28a1537bc7ebd2d45e0ec284070f2a`.
- Compiler branch `audit/h4-e36-2-decoder-contract`; PR #128 OPEN / DRAFT / UNMERGED; exact head `654e5ff2922bd18083ab84bf30c30cc24f496fba`; base recorded by PR metadata as `0204cdb41d9b5c05e8cb413c9b36c843b21d9d24`.
- PR #128 is an AMD64 decoder architecture/evidence and source-encoding workflow repair proposal. It contains no compiler implementation, native DevAgent, decoder implementation, corpus freeze or baseline promotion.
- Other open compiler work remains extensive, including PRs #130, #122, #121, #120, #119, #118, #117, #115, #113, #111, #109, #107, #101, #99, #96, #95, #94, #93, #92, #91, #89, #88, #87, #86, #85, #84, #80, #79, #78, #76, #75, #72, #69, #67, #66, #63, #62, #60, #59, #57, #55, #54, #52, #50, #49, #48, #47, #46, #45, #44, #43, #42, #41, #39, and #38. Do not treat their presence as accepted or merged work.
- Compiler open issues include #1, #8, #9, #10, #14 and the newer audit/qualification issues. Issue #14 remains OPEN.
- IDE default branch `main`; PR #3 roadmap and PR #1 compiler pin remain OPEN. Latest available policy run is #44594245147 SUCCESS on PR #3 head `8901226ea82bd74e7520054df7ca059338ce3100`.
- Engine default branch `main`; PR #2 roadmap and PR #1 compiler pin remain OPEN. Latest available policy run #44594247991 SUCCESS on PR #2 head `78242c74abbfebc3a6ab639491f673d886558c30`.
- Honour War default branch `main`; PR #15 compiler pin remains OPEN. Latest available stack validation #44178026612 SUCCESS on main commit `6608c5607e187f05b39b198eeb595c2e89af595b`; a later issue-annotation run #46849682100 was SKIPPED, not a game build.
- The six mandatory read-first files were fetched from the live compiler default branch before this status update: AGENTS.md, AI_START_HERE.md, Docs/AI-SESSION-STATE.md, Docs/AI-DEVELOPMENT-PLAN.md, Docs/AI-ISSUE-REGISTER.md, README.md. Relevant compiler source and Stage 7A tests were also fetched. Renderer roadmap was not required because no renderer work was performed.

### Exact-head Windows CI evidence
- Compiler run #47242314147 on PR #128 head `654e5ff2922bd18083ab84bf30c30cc24f496fba`: SUCCESS. Job `windows-stage7a` / `144735966416`; checkout, source encoding, R2.6 contracts, R2.7 cross-artifact audits, native compiler control-flow tests, evidence binding and artifact upload all concluded SUCCESS.
- This workflow run establishes the job's success only. The retrieved job metadata did not expose per-test stdout/totals; therefore no new numeric test total is asserted here. The Stage 7A harness declares 8 positive, 12 negative and 3 instruction checks (23 total), but the exact run output was not independently extracted in this session.
- The latest run head is a PR candidate, not the default branch. It does not qualify 7B, 7C, 7D, 7E, the 83-case original M1-M6 replay, native self-hosting or the AI agent.

### Compiler and DevAgent status
- Current compiler remains Stage 0 PowerShell/.NET bootstrap `Stage0/SharnouCompiler.ps1`; no self-hosted native Sharnou compiler has been established by the evidence reviewed in this run.
- Stage 7A source/test are present; Stage 7A has historical Windows CI evidence, and this run's exact PR-head workflow step passed. No new runtime or user-local test was run.
- Frozen M1-M6 original-archive provenance and the E.4 historical failure versus isolated Fix1 adjudication remain unresolved in the latest session record. PR #6 is not merged into default.
- 7B remains proposal-level; 7C-7E remain incomplete.
- PR #7 remains a native test orchestrator, not an AI code-generating agent. PR #18 remains an open/draft process-broker foundation whose current head lacks current-head security acceptance. No production inference runtime, task-to-patch agent, durable AI worker journal/checkpoint recovery, persistent Windows host deployment, forced-restart proof or end-to-end autonomous issue-to-PR proof is established. Model-facing process execution remains DISABLED.
- Native SharnouDevAgent.exe as defined by the acceptance criteria: NOT BUILT / NOT QUALIFIED / NOT DEPLOYED. No verified import-table report or final agent SHA-256 exists.
- External prerequisites not yet proven available: explicitly provisioned OpenAI API credentials, Perplexity API credentials, a persistent Windows host/service deployment target, and least-privilege GitHub credentials for the eventual agent. No provider connectivity is claimed.

### Change and test accounting
- Repository: Sharnou/Sharnou-Compiler.
- Branch: default `Sharnou-Compiler` (status-only exception).
- Starting default HEAD: `77f0f069fd28a1537bc7ebd2d45e0ec284070f2a`.
- Changed paths in this session: `Docs/AI-SESSION-STATE.md` only. No compiler source, tests, fixtures, workflows, runtime, Engine or game source changes.
- New workflow runs dispatched: none.
- Workflow run inspected: #47242314147 SUCCESS; job #144735966416 SUCCESS. Numeric positive/negative case totals from that run: NOT EXTRACTED. Other recent runs noted above are policy/stack checks and are not agent acceptance.
- Native agent build/runtime: NOT RUN / NOT AVAILABLE.
- Evidence classification: repository/static inspection; WINDOWS CI PASS only for the exact workflow/job listed above; all native agent/service/restart and end-to-end agent gates NOT RUN or BLOCKED.

### Next dependency-ordered action
1. Continue the active compiler candidate's exact-head technical qualification without merging PR #128 or promoting unadjudicated artifacts.
2. Resolve the baseline provenance and E.4 adjudication before accepting the historical baseline or proceeding with any dependent compiler milestone.
3. Reconcile the current accepted 7B proposal against the frozen baseline and ABI gates, then implement only on a dedicated feature branch with same-head combined Windows evidence.
4. In parallel only where dependencies permit, inspect and advance the actual DevAgent DGA implementation beyond design/test-orchestrator scaffolding; keep model-facing process execution disabled until the security broker, inference/runtime, policy and recovery gates pass.
5. Persist the next run's status and update issue #8 again.


## Scheduled governance update - 2026-12-04 08:18 Africa/Cairo

- Re-read the live mandatory files on default branch `Sharnou-Compiler`: `AGENTS.md`, `AI_START_HERE.md`, `Docs/AI-SESSION-STATE.md`, `Docs/AI-DEVELOPMENT-PLAN.md`, `Docs/AI-ISSUE-REGISTER.md`, and `README.md`. Starting default-branch HEAD: `77f0f069fd28a1537bc7ebd2d45e0ec284070f2a` (latest commit found by repository commit search).
- Compiler PR #6 is OPEN / UNMERGED; its baseline Windows runs remain [44700641397](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44700641397) SUCCESS (83/83) and [44700641419](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44700641419) SUCCESS (Stage 7A 23/23). The connector did not expose a live PR head SHA, so the historical head `9dfe1bc09685a6f7deb9d29b5192b1aae0686039` is not re-certified as the current PR head in this run. PR #5 remains OPEN / UNMERGED; historical run [44693097619](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44693097619) SUCCESS (Stage 7A 23/23; Stage 7B 32/32). PR #4 and PR #7 remain OPEN; no PR was modified.
- Current default HEAD `77f0f069fd28a1537bc7ebd2d45e0ec284070f2a` has no push workflow run returned by the commit-run query; current-head Windows compiler tests are NOT RUN. Historical default encoding-gate runs [47074722804](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47074722804) and [47074794597](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47074794597) both FAILED before compiler tests: source-encoding step failed, Stage 7A step SKIPPED, exit 1, compiler tests executed 0 (0 passed / 0 failed). The later candidate PR #128 run [47242314147](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47242314147) was SUCCESS on candidate head `654e5ff2922bd18083ab84bf30c30cc24f496fba`; all job steps succeeded, but this does not qualify the default branch, the frozen baseline, or any undecided milestone.
- No compiler source, tests, fixtures, workflows, runtime, Engine, IDE, or game paths changed. No source SHA-256 or executable artifact was produced in this run. No milestone was selected, ranked, approved, accepted, promoted, or advanced; actual-output qualification remains mandatory.
- Per the user's standing instruction, ChatGPT-based SharnouDevAgent development is permanently stopped unless the user explicitly reverses that instruction. No agent design, source, milestone, research, reverse-engineering or implementation work was performed. The recurring automations `Sharnou DevAgent Progress` and `Advance Sharnou Stack` were disabled successfully to prevent future ChatGPT-scheduled agent development. This is an automation-control change, not a claim about the agent's external implementation state.
- Evidence classifications: REPOSITORY PRESENT / STATIC REVIEWED for current repository governance documents and PR/issue records; WINDOWS CI PASS only for the exact historical/candidate runs above; BLOCKED for the default-branch encoding gate; NOT RUN for compiler tests on current default HEAD and for native agent build/runtime in this run.
- Next: no ChatGPT DevAgent task. Compiler-only activity must remain separate from the stopped agent track, must follow the actual-output qualification rule, and must not select or advance a milestone without inspected, exact-head evidence.


## 2026-12-22 - Blocker B3: Stage 7A UTF-8 source-encoding gate repaired

### Exact repository and branch identity
- Repository: `Sharnou/Sharnou-Compiler`.
- Starting default branch: `Sharnou-Compiler`, exact HEAD `e36b93b0affd090a75eb70e1aa9c03e976895523`.
- Fresh isolated branch: `fix/stage7a-utf8-encoding-gate-20261222`, created directly from that exact HEAD.
- Implementation commit tested by Windows CI: `a0c62c15b14c778ccf55106c3ad512635a883620`; parent `e36b93b0affd090a75eb70e1aa9c03e976895523`; tree `faaced0f5ae5f2ddd9a79befe71473f911a004f6`.
- Added `Tests/Test-SourceEncoding.ps1` (Git blob `b9e0a99ed45f73cd7a6449c512b5cc6c48afddf6`) because it was absent from the starting default tree.
- Updated `.github/workflows/stage7a-control-flow.yml` (Git blob `d7f7c03ba85feae69eedb2116a8cad8262f76492`).
- Preflight found no dedicated B3 branch/PR. PR #128 contained a related validator on a separate decoder workstream, but its branch was 589 commits ahead and 11 behind the exact starting default HEAD and included extensive unrelated changes; it was not a safe isolated B3 base. PRs #217/#218 were unrelated Codespaces-specific Stage 7A work.

### Encoding validator contract and implementation
- Scans Git-tracked repository text/source files selected by explicit text extensions and conventional text-file names.
- Uses a strict UTF-8 decoder; rejects the UTF-8 BOM byte prefix `EF BB BF`, malformed UTF-8, and every embedded NUL byte.
- Accepts valid multi-byte UTF-8 in Markdown/documentation and other files without an explicit ASCII-only requirement.
- Retains strict ASCII enforcement for files under `Manifests/` or `Schemas/`, files named as manifests/schemas, `SHA256SUMS.txt`, and Base64/SHA-256 sidecars.
- Includes six self-tests: ASCII accepted; multi-byte UTF-8 accepted; BOM rejected; invalid UTF-8 rejected; embedded NUL rejected; non-ASCII rejected under the strict-ASCII policy.
- The compiler, PE verifier, existing Stage 7A test runner, and M1-M6 baseline files were not modified.

### Exact-head Windows Server 2022 CI evidence
- Workflow run [51179784373](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51179784373).
- Exact workflow head: `a0c62c15b14c778ccf55106c3ad512635a883620`.
- Runner: Microsoft Windows Server 2022, image `windows-2022`, OS build `10.0.20348`.
- Job `windows-stage7a`: SUCCESS.
- Step `Verify source encoding`: SUCCESS; self-tests 6 passed / 0 failed / 6 total; 31 tracked text/source files scanned; no BOM, malformed UTF-8 or NUL findings. The current starting-tree inventory had zero files in the strict-ASCII manifest/schema/hash/Base64 categories.
- Step `Execute Stage 7A`: SUCCESS; Stage 7A 23 passed / 0 failed / 23 total (8 positive runtime cases, 12 negative diagnostic cases, 3 instruction checks); `Stage 7A test result: PASS`; `Combined result: PASS`.
- The raw job log was retrieved and inspected. It confirms both requested steps succeeded and the 23/23 total was printed on the exact tested commit.

### Pull request and disposition
- Draft PR [#270](https://github.com/Sharnou/Sharnou-Compiler/pull/270), base `Sharnou-Compiler`, head `fix/stage7a-utf8-encoding-gate-20261222`.
- PR remains OPEN / DRAFT / UNMERGED for owner review.
- Blocker B3 technical repair and exact-head Windows CI gate: **WINDOWS CI PASS** on commit `a0c62c15b14c778ccf55106c3ad512635a883620`.
- This does not close the separate Issue #10 user-local acceptance requirement, qualify the 83-case baseline, or authorize any merge/promotion.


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


## 2026-12-22 - Blocker B2: Windows x64 stack probing, unwind metadata and runtime ABI

**Disposition: WINDOWS CI PASS on the isolated B2 Draft PR candidate; owner review and ABI acceptance remain pending.**

### Branch and implementation identity
- Branch: `fix/win64-abi-unwind-stackprobe-20261222`.
- Exact B1 parent: `00762d4eaa4d3754160ad9dc942d3e64dc00c87a` on `fix/m6-83case-baseline-reconcile-20261222`.
- Exact code-bearing commit qualified by Windows CI: `060ab30102c70755db5ae1ed41716b407813a0a5`.
- Draft PR [#272](https://github.com/Sharnou/Sharnou-Compiler/pull/272), targeting the B1 branch; OPEN / DRAFT / UNMERGED. The branch and Draft PR already existed when this execution began; their parent/head relationship was verified before continuing.
- No changes to the default branch, PR #270 or PR #271. B1 remains the base layer and is not modified by this candidate.

### Bounded implementation and test corrections
- Integrated the bounded Windows x64 stack-probe helper, page-by-page probing before fixed `sub rsp, imm32`, `.pdata` `RUNTIME_FUNCTION` records, `.xdata` Version 1 `UNWIND_INFO`, and six-section PE verifier checks. The stack probe is a private leaf helper (`__sharnou_chkstk`), not an imported CRT/MSVC `__chkstk` dependency.
- Added/activated `Tests/Test-StackProbe.ps1`, `Tests/Test-RbxAbiPreservation.ps1`, and `Tests/Test-Win64AbiPlanner.ps1` in the Windows 2022 baseline workflow. The test runner keeps historical four-argument M1-M6 compatibility mode process-scoped and restores the previous environment value in `finally`.
- Stack test builds and runs a 17,000-local multi-page frame, verifies both `UWOP_ALLOC_LARGE` encodings, validates prologue/epilogue unwind structure, and requires rejection of a truncated exception directory and unsupported unwind-info version.
- Runtime ABI test verifies argument values/order for 4, 5, 6, 8 and 16 integer arguments; 17-parameter rejection; live RSP alignment; preservation of RBX, RBP, RSI, RDI and R12-R15; and higher-arity Windows API calls.
- Planner suite checks type widths, register/stack placement, shadow space, alignment, return classification, supported descriptor types and fail-closed boundaries (including 16 accepted / 17 rejected arguments).
- Two test-harness-only defects found on intermediate candidate heads were corrected before qualification: the RBX fixture expected-output array had the 8-argument result in the wrong position, and the planner's final throw expression had invalid PowerShell quoting. The corrected suites pass on the exact code-bearing head below.
- The stack-probe PE is now retained in the CI evidence artifact instead of being deleted with its temporary build directory. The A4 C4/COM-specific `NC3B3*` chain was inspected but deliberately not transplanted; it is not part of this bounded ABI change.

### Exact-head Windows Server 2022 evidence
All four final runs identify the same code-bearing head `060ab30102c70755db5ae1ed41716b407813a0a5` and completed SUCCESS:
- Push M1-M6 + ABI: [run 51192496352](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51192496352), job `windows-m6-83`.
- Push Stage 7A: [run 51192496308](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51192496308), job `windows-stage7a`.
- Pull-request M1-M6 + ABI: [run 51192503404](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51192503404), job `windows-m6-83`.
- Pull-request Stage 7A: [run 51192503449](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51192503449), job `windows-stage7a`.

Verified totals on the exact code-bearing head:
- Source encoding: **6/6** self-tests; 41 tracked text/source files valid UTF-8 without BOM/NUL; 2 manifest/schema/hash/base64 files satisfy strict ASCII.
- Frozen M1-M6 baseline: **83/83** (Stage 2 25/25, Stage 4 20/20, PE verifier 4/4, Stage 5 25/25, Stage 6 9/9).
- Stack probe and unwind: **6/6**.
- RBX/nonvolatile Win64 runtime ABI: **24/24**.
- Typed Win64 ABI planner: **61/61**.
- Stage 7A: **23/23**.
- Functional regression total: **197/197** (83 + 6 + 24 + 61 + 23); source-encoding meta-tests are separately **6/6**.

### Generated PE evidence and integrity
- Push artifact [17605070097](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51192496352/artifacts/17605070097), 58,985 bytes, ZIP SHA-256 `0159008721ec1e7926c23529e946b0a00ba277ec0ac1fa1a02cf86a21a04acb9`.
- The artifact contains `StackProbeMultiPage.exe` (193,024 bytes; SHA-256 `31bc6bb69c8aa34727dee49b55f63226ddc9d1e2d00f19ac1368ac528dc396b2`) and `RuntimeABICalls.exe` (14,336 bytes; SHA-256 `5632dc8b55d8fa467914d1b707e7002fe20fe11a93f110917770f28e9625bfda`). The PR run produced the same two binary hashes in artifact [17604945370](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51192503404/artifacts/17604945370).
- Independent inspection of the downloaded push artifact confirmed both images are AMD64 PE32+ with exactly six sections: `.text`, `.rdata`, `.idata`, `.reloc`, `.pdata`, `.xdata`. The large-frame image has a 24-byte exception directory with two `RUNTIME_FUNCTION` entries; the runtime ABI image has a 96-byte exception directory with eight entries. The test/verifier additionally checks unwind record bounds and encodings.
- Compiler SHA-256: `21b6ab67801e1fb2ea9fadac3337f88e13eac954694664aaf0642670cad2b8b6`.
- PE verifier SHA-256: `048f7f102e796b5b52f8e7ce11cef88922e095a5dd34d2c75fe35f0b07f321b4`.

### Acceptance boundary
This establishes candidate Windows CI evidence for stack probing, static PE unwind metadata, runtime nonvolatile-register preservation, stack alignment, bounded argument passing and the typed ABI planner. It does **not** establish OS exception-dispatch/unwind-walk execution via `RtlLookupFunctionEntry`/`RtlVirtualUnwind`, a complete declarative imported-API signature-to-codegen pipeline, independent owner/verifier approval, default-branch integration or final ABI acceptance. Keep Issue #1 and Issue #8 OPEN; keep PR #272 Draft and unmerged. Do not merge/promote or mark Milestone 7B accepted from CI alone.


## 2026-12-22 - Milestone 7B: Boolean expressions and structured control flow

**Disposition: WINDOWS CI PASS on the isolated candidate code-bearing head; owner review and integration remain outstanding.**

### Candidate identity and branch lineage
- Fresh branch: `milestone-7b-boolean-control-flow-20261223`.
- Exact base: B2 branch `fix/win64-abi-unwind-stackprobe-20261222`, commit `b7838c649e867f8580b5b11f63af9d3828651be6`.
- Code-bearing head qualified by Windows CI: `e40b0e053cd598ea72473f5bc90bd50ec9f71490`.
- Draft PR [#273](https://github.com/Sharnou/Sharnou-Compiler/pull/273), targeting the B2 branch; OPEN / DRAFT / UNMERGED.
- Stale PR #5 (`automation/milestone-7b-boolean-loop-return`, commit `0b8dee87b699eabcaaac37f111686231fb29a82c`) was inspected as historical reference only. No blind copy, merge, or transplant of its candidate implementation was performed.
- Default branch and PRs #270, #271, and #272 were not modified.

### Implementation
- Added strict `Boolean` values with `true`/`false` literals. Integer and Boolean types are distinct. Comparisons and logical operators produce Boolean. Boolean values are represented internally as normalized 32-bit 0/1.
- Added precedence-aware parsing for `!`, comparisons, `&&`, and `||`; AND and OR are runtime short-circuit operations. The positive tests verify both skipped and evaluated side-effecting RHS function calls.
- `if` and `while` accept Integer or Boolean conditions for compatibility.
- Added `break` and `continue` with an innermost-loop target stack; out-of-loop use is rejected with source locations.
- Nested Integer returns inside if/else, while, and lexical blocks branch to a single shared function epilogue.
- Boolean parameters and returns are rejected at the Windows x64 function/import ABI boundary pending an explicit ABI contract. Boolean values are not silently marshalled through Integer slots at a native boundary.
- B2 stack-probe, nonvolatile-register, ABI-planner, and `.pdata`/`.xdata` logic is retained. No A4 C4/COM compiler or verifier subsystem was added.
- The frozen M1-M6 runner sets `SHARNOU_BASELINE_M1_M6=1` only within its existing compatibility scope. In this mode the compiler preserves the archived four-argument and top-level/final-return expectations while the normal compiler accepts the expanded Milestone 7B language. The environment is restored by the runner's `finally` block; this does not alter archived test or fixture bytes.
- First execution attempts exposed two candidate-gate mismatches: Stage 4's historic "return must be last top-level function statement" case became obsolete under nested returns, and one PowerShell branch-probe marker returned a scalar rather than an array. The bounded legacy-mode compatibility check and explicit array wrapping corrected these. Failed attempts remain visible in GitHub Actions history.

### Exact-head Windows Server 2022 verification
The following four workflows all completed SUCCESS on the same code-bearing head `e40b0e053cd598ea72473f5bc90bd50ec9f71490`:
- Push full M1-M6 + B2 ABI + Stage 7A/7B workflow: [51197179830](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51197179830).
- Push Stage 7A/7B entry workflow: [51197179947](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51197179947).
- PR full M1-M6 + B2 ABI + Stage 7A/7B workflow: [51197196627](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51197196627).
- PR Stage 7A/7B entry workflow: [51197196506](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51197196506).

Results on the exact code-bearing head:
- Source encoding: **6/6** self-tests; **62** tracked repository text/source files valid UTF-8 without BOM and without NUL.
- M1-M6 frozen baseline: **83/83** (Stage 2 25, Stage 4 20, PE verifier 4, Stage 5 25, Stage 6 9).
- Stack probe / unwind metadata: **6/6**.
- RBX and nonvolatile Win64 runtime ABI: **24/24**.
- Typed Win64 ABI planner: **61/61**.
- Stage 7A: **23/23**.
- Stage 7B: **39/39** (20 positive runtime, 15 negative source-location/type/ABI, 4 decoded branch-destination tests).
- Functional total: **236/236**. Encoding meta-tests are separately **6/6**.

### Generated PE and branch-destination evidence
Push artifacts:
- [Win64 ABI evidence, artifact 17606222916](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51197179830/artifacts/17606222916): 59,003 bytes; ZIP SHA-256 `fef88462392a73dadfe9594188d1542accc17f232890c56680494e571f03151e`.
- [Stage 7B branch evidence, artifact 17605148490](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51197179830/artifacts/17605148490): 6,748 bytes; ZIP SHA-256 `8cb2c76b89794984af6ed5a29d913859b7d051c4f004c52382fc9b2bedbad68b`.

PR artifacts:
- [Win64 ABI evidence, artifact 17606291552](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51197196627/artifacts/17606291552): 59,003 bytes; ZIP SHA-256 `aed849c7880751293b05da2c961bf9bb6f0633f70359ac5b0eef2a21cb4228b0`.
- [Stage 7B branch evidence, artifact 17607205190](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51197196627/artifacts/17607205190): 6,748 bytes; ZIP SHA-256 `273f3247974c033cc2f6338b6e0a8232e30bb748bbc1ff784a33f3ca7cf887c3`.

The push and PR ZIPs were downloaded and independently inspected. They contain byte-identical PE payloads across push and PR:
- `05-AndSkipRight.exe`: 6,144 bytes; SHA-256 `5bb36f8915fc31113dad182b1a9c4f9aa9f63fd1f4885758b4defada11e49ef3`.
- `07-OrSkipRight.exe`: 6,144 bytes; SHA-256 `295fb79d05667c86328539a2e2cc30f579db30ac162108be1d9724d87637d7ff`.
- `12-BreakSingleLoop.exe`: 6,144 bytes; SHA-256 `317ca3bc84b4a8638cfda53b49757b1d568ecc04e69e32aa6bfb1e125c30f70b`.
- `13-ContinueSingleLoop.exe`: 5,632 bytes; SHA-256 `67f82f53e37f6bba97fe2f6d51e4ad55c93462726ad6013fc17c755996aa3792`.
- `19-ReturnInsideNestedBlock.exe`: 6,144 bytes; SHA-256 `d87b329cce09ddc719deecfec4c29965360f8a5ed8528c0145345c0b8bfeccdc`.

The branch artifact's JSON manifest records `testCount=39`, `passed=39`, `failed=0`, and the five decoded target patterns. Each PE is AMD64 PE32+ and has exactly six sections including `.pdata` and `.xdata`; the images have populated exception directories. The B2 large-frame stack-probe and runtime-ABI evidence remains byte-identical in the push and PR workflows:
- `StackProbeMultiPage.exe`: SHA-256 `0bd4b3aa37b9a360e82a9ffabec025004e96e77cac70767b20497adcdf63eda0`.
- `RuntimeABICalls.exe`: SHA-256 `e47985a00eb2505ba689ed5301d072b85c124fa6fcc89ac31571296cf45d4de9`.

Compiler SHA-256: `173b6d9de9cf0a99984a79101823f519e15d0edb23071d79bad5d319b830f3df`.
PE verifier SHA-256: `048f7f102e796b5b52f8e7ce11cef88922e095a5dd34d2c75fe35f0b07f321b4`.

### Acceptance boundary
This is an exact-head Windows CI and generated-PE candidate PASS. It is **not** owner acceptance, default-branch integration, merge/promotion authorization, or authorization to advance to Milestone 7C. OS-level exception-dispatch/unwind-walk qualification using `RtlLookupFunctionEntry`/`RtlVirtualUnwind` remains outside B2/B7 scope. Boolean Win64 function parameters and returns remain intentionally unsupported and fail closed. Keep PR #273 OPEN / DRAFT / UNMERGED pending owner review.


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

**Historical code-bearing-head record: Windows Server 2022 CI PASS on `a4dc700d88952c4bac1740d536a3296c34320291`. This record is retained for provenance; exact-head qualification on `53ece2635e116d9c08770a25e1811f7a07629f7a` is recorded below.**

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

## Milestone 7C final exact-head Windows Server 2022 qualification — 2026-12-23

**Exact tested head:** `53ece2635e116d9c08770a25e1811f7a07629f7a`  
**Branch:** `milestone-7c-explicit-primitives-20261223`  
**Base:** `milestone-7b-boolean-control-flow-20261223` at `e79f298db8a0782b608614a3faf6e61874ed6005`  
**Draft PR:** [#274](https://github.com/Sharnou/Sharnou-Compiler/pull/274), OPEN / DRAFT / UNMERGED.  
**Disposition:** exact-head Windows CI and raw artifact audit PASS; owner acceptance remains pending.

### Exact-head push and pull-request workflows

All four runs identify the exact head SHA above; all completed on Microsoft Windows Server 2022 build `10.0.20348` with conclusion SUCCESS:

| Workflow | Event | Run |
|---|---|---|
| Stage 7A/7B/7C combined entry | push | [51208313122](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51208313122) |
| Full M1–M6 + Win64 ABI + Stage 7A/7B/7C | push | [51208313139](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51208313139) |
| Stage 7A/7B/7C combined entry | pull_request | [51208321386](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51208321386) |
| Full M1–M6 + Win64 ABI + Stage 7A/7B/7C | pull_request | [51208321372](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51208321372) |

The PR events report PR #274 with head `53ece2635e116d9c08770a25e1811f7a07629f7a` and base `e79f298db8a0782b608614a3faf6e61874ed6005`.

### Exact case totals

- Source encoding validator: **6/6** self-tests; **81** tracked text/source files valid strict UTF-8 without BOM and containing zero NUL bytes; 2 manifest/schema/hash/Base64 files also pass strict ASCII.
- M1–M6 frozen regression baseline: **83/83** = Stage 2 25 + Stage 4 20 + PE verifier 4 + Stage 5 25 + Stage 6 9.
- Win64 ABI: **91/91** = stack-probe/unwind 6 + RBX/nonvolatile runtime ABI 24 + typed ABI planner 61.
- Stage 7A: **23/23**.
- Stage 7B: **39/39**.
- Stage 7C: **26/26** = 14 positive runtime examples, 7 source-located rejection cases, 2 fail-closed runtime cases, and 3 PE/machine-code checks.
- Functional total: **262/262** (83 + 91 + 23 + 39 + 26). Encoding meta-tests are separate: **6/6**. Total reported check records: **268/268**.

The Stage 7C positive cases exercise Int8/16/32 extrema, UInt8/Byte/UInt16/UInt32 maxima, all four signed Int64 print boundaries, UInt64 maximum, checked and truncating conversions/sign extension, Int64 arithmetic, 64-bit register argument/return, fifth stack argument, signed/unsigned comparisons, Byte[] and Int64[] allocation/index/read/write/length, string concatenation/indexing/character extraction/substring, Win32 file read/write round-trip, and GetCommandLineA. The two runtime-negative tests assert checked-narrowing and array-bounds failures exit exactly 1. The three PE checks assert the six-section layout, qword immediate emission, and independent verifier acceptance.

### Raw Windows Actions artifact archives

The six archives were downloaded from the exact-head full push and PR runs. SHA-256 was recomputed locally over the downloaded ZIP bytes:

| Artifact | Run / artifact ID | Size | ZIP SHA-256 |
|---|---|---:|---|
| Stage 7C primitive PE evidence (push) | 51208313139 / 17609494001 | 24,895 B | `839b8b5bc743a299b9643045d930755656c17b60978f71922c9105955cddc0e2` |
| Stage 7C primitive PE evidence (PR) | 51208321372 / 17609788254 | 24,895 B | `9536029689ccd7b0a42aae2d829577e1da784bbff6e6a3a5b6222ee3e7e78482` |
| Stage 7B branch evidence (push) | 51208313139 / 17611360292 | 7,170 B | `e42f6b202663dfd56f85a243779dd7087462acffae11bce5f2e21a533fb95ccb` |
| Stage 7B branch evidence (PR) | 51208321372 / 17611002481 | 7,170 B | `87fbbd4905d9bc3e8de100961e9734d8375bea8ea4c1156775bd3a783ca5e2d7` |
| Win64 ABI PE evidence (push) | 51208313139 / 17609069268 | 59,196 B | `1b95a2f070ab9ca85092ffe388570f1901c064108ee6344003351c9da1e4c6d9` |
| Win64 ABI PE evidence (PR) | 51208321372 / 17611336315 | 59,196 B | `c169abb8cec1d3f003514258a03b0d8fb5b7f72833d06f174e158e529292693b` |

The Stage 7C archives each contain 26 entries and a manifest declaring 26 passed, 0 failed, 26 total; the manifest lists 14 qualifying positive executables. All 17 PE files in each archive (14 positive executables, 2 controlled-runtime-failure executables, and 1 machine-code probe) were parsed from raw bytes: MZ/PE signatures valid, AMD64 machine `0x8664`, PE32+ magic `0x20B`, exact sections `.text/.rdata/.idata/.reloc/.pdata/.xdata`, and a non-empty exception directory with a size divisible by 12. Stage 7B archives contain five PE executables and the branch evidence manifest; Win64 ABI archives contain `RuntimeABICalls.exe` and `StackProbeMultiPage.exe`. The paired push/PR artifacts have different ZIP wrapper hashes, but their corresponding payload files are byte-identical.

### Disposition and boundaries

The failed initial run [51204761187](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51204761187) on earlier head `c532f4f174bb969e644023bdbb3cb0053ba9f192` is retained as failure history, not counted in the final gate. Its five Stage 7C failures were addressed by the preserved-RAX signed-printer fix and representability-aware cast guards described above. The final exact-head runs repeat the complete tests successfully without removing or weakening any Stage 7C assertion.

No merge, default-branch promotion, release, or milestone acceptance is authorized by these CI results. The default branch remains unchanged. PRs #270–#273 remain untouched and open. PR #274 remains OPEN / DRAFT / UNMERGED for owner review. Milestones 7D–7F remain BLOCKED until the owner explicitly reviews and accepts 7C.


## 2026-12-23 — Milestone 7C-2A: structs and deterministic field layout

**Candidate branch:** \`milestone-7c-structs-layout-20261223\`  
**Base:** \`milestone-7c-explicit-primitives-20261223\` at exact SHA \`0e30d19c3d11b969d878b93f1183c75b2a7ef0a7\`  
**Code/test candidate head:** \`01225521241a0aa935c894f6c7c9d3375c823d8a\`  
**Draft PR:** [#275](https://github.com/Sharnou/Sharnou-Compiler/pull/275), OPEN / DRAFT / UNMERGED, base SHA \`0e30d19c3d11b969d878b93f1183c75b2a7ef0a7\`.

### Implemented scope

- Top-level \`struct Name { field: Type; ... }\` declaration collection and a compiler type-registry layout table.
- Primitive field types and previously-defined nested structs; direct recursive/self-containing and not-yet-complete field types fail closed.
- Natural field alignment, per-field byte offsets, inter-field padding, tail padding and total size.
- \`sizeof(Type)\`, \`offsetof(Type, field)\`, struct literals with omitted fields zero-initialized, stack-frame aggregate local storage, nested field reads/writes and aggregate value copies.
- Internal struct parameters are passed by pointer/reference. Struct returns use a hidden structure-return destination pointer (sret), shifting the explicit internal argument registers/stack positions.
- External/native builtin calls reject struct-by-value arguments with source-located diagnostics.
- Existing frame allocation remains in 16-byte slot units and the inherited stack-probe/Win64 ABI checks pass.

### Source identity at code-bearing head

- \`Stage0/SharnouCompiler.ps1\` blob: \`1e09ff5cecf5267bd5c5576eae246c0cf3b64458\`.
- \`Tests/Test-Stage7C.ps1\` blob: \`d908cd64e4142d7fdf55a77d66c23ae5cdd5ce20\`.
- \`.github/workflows/stage7a-control-flow.yml\` blob: \`4a05554e9ca515b82c35afb44a47dffab2ca1b03\`.
- \`.github/workflows/milestone6-baseline.yml\` blob: \`7ea424a252b5a217918544c476adc8f18cf264fa\`.
- Added examples:
  - \`16-StructLayout.sharnou\` blob \`a75d1446d54a5c7e61f7f090a57de8924673eec5\`.
  - \`17-NestedStructs.sharnou\` blob \`9a337e1eed565005fbb0a7eada799a502c062f94\`.
  - \`18-StructFieldMutation.sharnou\` blob \`0ecdaa7ec60f21244ff5540dfdb33e76e0b8086d\`.
  - \`19-StructArgumentByReference.sharnou\` blob \`833a8058848dbda55a586a5cb6c7594c45677c25\`.
  - \`20-StructReturnByHiddenSret.sharnou\` blob \`543f5a3eff331c147f1eaa615d4eca148f4b9310\`.

### Exact-head Windows Server 2022 qualification

All four workflows completed SUCCESS on exact code/test head \`01225521241a0aa935c894f6c7c9d3375c823d8a\`; runner image \`windows-2022\` / Microsoft Windows Server 2022:

| Event | Workflow | Run | Job | Result |
|---|---|---:|---:|---|
| push | M1-M6 + ABI + Stage 7A/B/C | [51227125092](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51227125092) | 158231182358 | SUCCESS |
| push | Stage 7A/B/C | [51227125125](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51227125125) | 158231160196 | SUCCESS |
| pull_request | M1-M6 + ABI + Stage 7A/B/C | [51227127716](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51227127716) | 158231224686 | SUCCESS |
| pull_request | Stage 7A/B/C | [51227127765](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51227127765) | 158231169139 | SUCCESS |

Observed totals on the full push and PR workflows:
- Source-encoding validator: 6/6; 86 tracked text/source files valid UTF-8 without BOM and without NUL; 2 manifest/schema/hash/Base64 files also strict ASCII.
- M1-M6 regression: 83/83 (Stage 2 25, Stage 4 20, PE verifier 4, Stage 5 25, Stage 6 9).
- Stack-probe/unwind: 6/6; RBX/nonvolatile runtime ABI: 24/24; typed Win64 ABI planner: 61/61 (ABI subtotal 91/91).
- Stage 7A: 23/23; Stage 7B: 39/39; expanded Stage 7C: 36/36.
- Functional/regression subtotal: **272/272**; separate encoding meta-tests: **6/6**.

Stage 7C's 36 checks are 19 positive runtime cases, 12 compile-time rejection/diagnostic cases, 2 fail-closed runtime cases, and 3 PE/machine-code/verifier checks. The five new rejection cases pin: self-recursive struct at line 2 column 11; duplicate field at line 3 column 5; unknown field read at line 5 column 13; assignment type mismatch at line 3 column 11; and struct passed to an external native builtin at line 3 column 31. The negative harness also asserts that no output executable remains after rejection.

The added positive assertions cover:
- Mixed-width layout: \`Mixed\` size 24, field offsets 0/8/16/20, signed and 64-bit field values, omitted-field zero defaults and independent aggregate copy.
- Nested layout: \`Inner\` size 8; \`Outer\` size 24; \`inner\` offset 4 and \`tail\` offset 16; nested leaf field reads.
- Primitive/nested field mutation.
- Caller-visible mutation through an internal struct-reference parameter.
- Internal struct return by hidden sret pointer while preserving the original input value.

### Raw artifact integrity and PE inspection

Push artifacts (all exact head \`01225521241a0aa935c894f6c7c9d3375c823d8a\`):
- Stage 7C evidence artifact **17619365065**, ZIP SHA-256 \`32bae44f62428a9467d1a292282db0ff3fdee21e490f090f7c3ce592f38c81b4\`.
- Win64 ABI PE artifact **17617948289**, ZIP SHA-256 \`52b1b1422e06b893af7f763c92d262b01cc41bfc67100f016bac44428ff627e3\`.
- Stage 7B branch evidence artifact **17619305773**, ZIP SHA-256 \`d9946a262336fc4b2bfc510a396f453ec2fdc16cd8734faf409b1079468c4d30\`.

PR artifacts:
- Stage 7C **17619021121**, ZIP SHA-256 \`2d3b784b0fbb2bfb10061dbafa4edb924d27680e736dd41d1b288107de4e8053\`.
- Win64 ABI **17618532237**, ZIP SHA-256 \`f816f8758e629199b167a39fb0f4b4c8e3b5a2abd180a57d0539d640e663297d\`.
- Stage 7B **17618613448**, ZIP SHA-256 \`12902dca6a1fb458b54c37a0c8f8825d500d3a82d4c2ce5ba3dfecad6acf168a\`.

The push and PR ZIP archives have identical entry sets and byte-identical corresponding payloads in all three evidence packages. Independently parsed **29 PE executables** (22 Stage 7C, 2 ABI, 5 Stage 7B): all have MZ/PE signatures, AMD64 machine \`0x8664\`, PE32+ magic \`0x20B\`, exact six sections \`.text/.rdata/.idata/.reloc/.pdata/.xdata\`, an exception directory in \`.pdata\`, each RUNTIME_FUNCTION code range mapped into \`.text\`, and each unwind-info RVA mapped into \`.xdata\`. Import descriptors were present and bounded in \`.idata\`. The Stage 7C evidence manifest reports 36 passed, 0 failed.

### Disposition and boundary

**7C-2A STRUCTS/LAYOUT: WINDOWS CI PASS ON EXACT CODE/TEST HEAD; OWNER ACCEPTANCE PENDING. PR #275 remains OPEN / DRAFT / UNMERGED.** This does not complete all of Milestone 7C: typed language-level pointers, slices, and explicit ownership/lifetime analysis remain outside this increment and are not claimed implemented or qualified. No 7D work is started.

The only source/test/workflow changes are on this isolated candidate branch. The default branch and PRs #270–#274 were not modified. The final documentation-bearing branch head receives a separate same-head Windows requalification; its run IDs and artifact digests are recorded in Issue #8 after that check completes.


## Milestone 7C-2B — typed pointers, bounds-checked slices and lexical ownership (2026-12-23)

**Disposition: technical candidate qualification PASS on exact source/test head; owner acceptance PENDING. Keep PR #276 OPEN / DRAFT / UNMERGED. No merge, promotion, default-branch change, or 7D work is authorized by these results.**

### Branch provenance and exact source identity

- The requested branch name `milestone-7c-pointers-slices-ownership-20261223` and Draft PR #276 were already present when this session began; this session continued that existing candidate rather than creating or replacing a branch/PR. The branch's merge base is exactly the requested 7C-2A commit `53e8d29490b942f9cb27bb3352932f66eee1f1bd`, with zero commits behind it. The 7C-2A parent branch is `milestone-7c-structs-layout-20261223`.
- Initial inspected candidate head: `306b75d76321b538576591a1f4f4bc2459a66d44`.
- Code/test implementation head after compiler and Stage 7C test changes: `9a2c8c4b9b9a9672254f6c9c4a881762ee385a5d`.
- Final exact-source checkout-hardening head used by the four qualification workflows: **`117b7231710ff7b509d1b21c6979e3aead6cb412`**. This commit includes the 7C-2B code/tests and both workflow changes that explicitly check out `github.event.pull_request.head.sha || github.sha` and verify the resulting `git rev-parse HEAD` against that expected SHA. The PR synthetic merge commit is therefore not substituted for the tested source head.
- At the 117b head, `Stage0/SharnouCompiler.ps1` blob is `51c334b40b932504756d8d92c0fd151c0745f1f0`; `Tests/Test-Stage7C.ps1` blob is `d694bd2cecd61e784261eb655b5cf37601acdbcb`; `.github/workflows/stage7a-control-flow.yml` blob is `038b108b950ea4c939459921e90cae30e251461b`; `.github/workflows/milestone6-baseline.yml` blob is `ff12fb7697ea2f78e68e43fca636c373cc655c1c`.
- Draft PR [#276](https://github.com/Sharnou/Sharnou-Compiler/pull/276) targets `milestone-7c-structs-layout-20261223` at the exact base SHA above. It remains OPEN / DRAFT / UNMERGED.

### Implemented language/compiler behavior

- Typed `Ptr<T>` values support the existing concrete primitive types, including Boolean and Integer, and defined struct pointees. `&` accepts addressable variables, fields and supported indexed lvalues; address-of rvalues, literals and temporaries is rejected. `*ptr` supports read and write; pointer-to-struct field access supports `(*ptr).field` and `ptr->field`. `null` is supported in a typed pointer context. Pointer type mismatches and invalid dereferences produce source-located diagnostics.
- The generated dereference path emits a null guard before each access; the fail path exits with code 1. The final machine-code probe counts separate null guards for the pointer example's read/write/read sites. Raw pointer arithmetic is rejected; no pinned/raw arithmetic capability is claimed.
- `Slice<T>` uses a fat descriptor (data pointer plus length), supports array range construction `arr[start..end]`, `slice(arr,start,end)`, `len(s)`, nested sub-slicing and checked indexed read/write. Current heap element families are intentionally bounded to `Byte[]`/`UInt8` and `Int64[]`. Creation checks negative start/end, start greater than end and end beyond source length; indexing rejects negative indices and indices greater than or equal to length. Runtime failure exits code 1.
- Lexical lifetime checks reject returning a pointer/slice to a stack-local binding or inner lexical block. Owned heap-array moves transfer ownership; later reads of the moved binding are rejected. Mutation or another move while a live pointer/slice borrow exists is rejected. Scope teardown unregisters lexical borrows.
- The internal Sharnou calling convention carries these descriptors. Pointer/slice descriptors are not accepted at external/native Win64 builtin boundaries in this increment; no native-ABI descriptor marshalling is claimed.
- Existing PE/ABI invariants remain in force: AMD64 PE32+, exact six sections `.text/.rdata/.idata/.reloc/.pdata/.xdata`, exception/unwind metadata, `__sharnou_chkstk` probing, 32-byte Win64 shadow store and 16-byte stack alignment. No external compiler, assembler, linker or SDK was added.

### Examples and test coverage

Added standalone examples:
- `Examples/Stage7C/31-TypedPointerBoolean.sharnou`
- `Examples/Stage7C/32-StructFieldPointer.sharnou`
- `Examples/Stage7C/33-HeapArrayPointerBorrow.sharnou`

Added fail-closed runtime fixtures:
- `34-SliceNegativeStartRuntimeFailure.sharnou`
- `35-SliceNegativeEndRuntimeFailure.sharnou`
- `36-SliceStartAfterEndRuntimeFailure.sharnou`
- `37-SliceNegativeIndexRuntimeFailure.sharnou`
- `38-NullPointerWriteRuntimeFailure.sharnou`

The final Stage 7C harness reports **70 passed, 0 failed, 70 total**: 29 positive runtime cases, 26 negative compile/diagnostic cases (source line/column pinned, with no executable retained), 10 fail-closed runtime cases, and 5 PE/machine-code/verifier checks. Added negative cases include raw pointer arithmetic, mismatched dereference result typing, mutation and move while a Ptr borrow is live, and use-after-move following callee transfer; the inherited cases cover rvalue address-of, typed pointer mismatch, stack-local and inner-block escape, borrowed-slice return escape, and slice-borrow exclusivity. The guard probes require at least three distinct `TEST RAX,RAX / JZ` null checks and unsigned/signed branch families for slice creation/index checks.

### Exact-head Windows Server 2022 workflows

All four final workflows completed SUCCESS. The full workflows explicitly log `Verified exact source commit: 117b7231710ff7b509d1b21c6979e3aead6cb412` on Microsoft Windows Server 2022 / `windows-2022`:

| Event | Workflow | Run | Job | Result |
|---|---|---:|---:|---|
| push | Stage 7A entry | [51238845858](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51238845858) | 158270055669 | SUCCESS |
| push | M1–M6 + Win64 ABI + Stage 7A/B/C | [51238845931](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51238845931) | 158270116177 | SUCCESS |
| pull_request | Stage 7A entry | [51238855432](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51238855432) | 158270087049 | SUCCESS |
| pull_request | M1–M6 + Win64 ABI + Stage 7A/B/C | [51238855449](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51238855449) | 158270150711 | SUCCESS |

Exact full-workflow totals on both push and PR:
- Source encoding: 6/6 self-tests; 104 tracked repository text/source files UTF-8 without BOM or NUL.
- Frozen M1–M6 regression: 83/83.
- Stack-probe and unwind: 6/6.
- RBX/nonvolatile Win64 ABI: 24/24.
- Typed Win64 ABI planner: 61/61.
- Stage 7A: 23/23; Stage 7B: 39/39; Stage 7C: 70/70.
- Functional/regression subtotal: **306/306** (83 + 6 + 24 + 61 + 23 + 39 + 70); encoding meta-tests are separate **6/6**, total reported records **312/312**.

### Raw artifacts, archive digests and PE inspection

Each full run uploaded Win64 ABI, Stage 7B branch and Stage 7C evidence. All six exact-head ZIP files were downloaded. SHA-256 below is computed over the raw ZIP archive bytes:

| Event | Evidence | Run / artifact ID | Size | ZIP SHA-256 |
|---|---|---|---:|---|
| push | Win64 ABI PE | 51238845931 / 17624185402 | 59,196 B | `e52f5f478fecf7ba8db0a44d1227f498cd8eee9bae4a6e565cdb1588b1872561` |
| push | Stage 7C PE | 51238845931 / 17623473614 | 64,319 B | `482078a3aec8f14813674003add498209f0f8edcd3f50ee869426a75521206db` |
| push | Stage 7B PE | 51238845931 / 17622993251 | 7,170 B | `eacdad5e589c35d0c16789487d41abe3c564a50b914b3d5c9fb8d096cccdb552` |
| pull_request | Win64 ABI PE | 51238855449 / 17623217230 | 59,196 B | `6e094ba21eb454b72bf96eecb291a01321504225540fba9e307e5256154b852f` |
| pull_request | Stage 7C PE | 51238855449 / 17623731129 | 64,319 B | `223372c0750764379f449a3cb0633f7ba7bfa67c5a9e125303fb605220a91328` |
| pull_request | Stage 7B PE | 51238855449 / 17623311922 | 7,170 B | `1857b3503f0ffdf0da42e822325c0e5bc5b40b25592db20822ee4413916953fd` |

The Stage 7C manifest declares 70 passed / 0 failed and contains hashes for 29 positive PE executables; all 29 hashes were recomputed from the ZIP payloads and matched the manifest. The Stage 7B manifest declares 39/39 and all five PE executable hashes match. The Win64 ABI archive contains `RuntimeABICalls.exe` and `StackProbeMultiPage.exe`. Push/PR archives have matching member sets and byte-identical corresponding payloads.

Independent raw parsing covered **49 PE files** (42 Stage 7C, 5 Stage 7B, 2 Win64 ABI). Every image has valid MZ/PE signatures, AMD64 machine `0x8664`, PE32+ magic `0x20B`, exactly `.text/.rdata/.idata/.reloc/.pdata/.xdata`, import directory bounded in `.idata`, relocation directory mapped to `.reloc`, populated exception directory mapped to `.pdata` with 12-byte RUNTIME_FUNCTION records, function code ranges inside `.text`, and unwind-info RVAs inside `.xdata` with Version 1 UNWIND_INFO. No PE-layout, import-directory, relocation-directory or unwind mapping defect was found.

### Governance and next action

The exact-head CI and artifact audit are technical qualification evidence, not owner acceptance. PR #276 remains OPEN / DRAFT / UNMERGED for owner review. Default branch and PRs #270–#275 were not modified by this work. Keep disposition **DEFER / owner review pending**; do not promote or begin 7D until the owner inspects and explicitly accepts the candidate.



## Increment 7D-1 — Typed CFG IR, mandatory verifier and mutation qualification (2026-12-23)

**Candidate implementation revision:** `2bee297ae89d98e21e3ca3dafa9350974e82e055` on `milestone-7d-typed-ir-verifier-20261223`.  
**Parent/base:** `milestone-7c-pointers-slices-ownership-20261223` at `749fb7ab51dbc1f4352376cff3d8bb29c5650951`.  
**Draft PR:** #277 — OPEN / DRAFT / UNMERGED, targeting the exact 7C-2B base above.

### Delivered implementation

- Added `ConvertTo-SharnouIR` to lower validated `__entry` and declared functions into `ModuleIR`, `FunctionIR` and `BasicBlockIR` records. Blocks include `entry`, `if.then`, `if.else`, `if.merge`, `while.cond`, `while.body`, `while.exit` and `epilogue` where applicable.
- Added typed `%vN` single-definition virtual registers, typed parameter and local frame-slot metadata, explicit control-flow terminators, typed memory/pointer/field/index operations, null/bounds guard operations, calls and typed epilogue return merges.
- Added `Verify-SharnouIR` before machine-code buffer initialization and before any x64 emitter is invoked. It validates function/block structure, block targets, terminators, register definitions and uses, CFG dominance, Phi edge operands, opcode types, pointer and field layouts, internal call signatures, return types and required guard instructions.
- Added deterministic `-EmitIRPath` JSON serialization and `-VerifyIRJsonPath` injection that invokes the same verifier without entering code generation. The mutation suite confirms malformed JSON is rejected before any output executable is created.
- Added three standalone examples under `Examples/Stage7D/`, `Tests/Test-Stage7D.ps1`, and hooks in `Test.ps1` plus both Windows Server 2022 workflows. Both workflows now trigger for the 7D push branch and the 7C-2B PR target/source branches.
- Nine verifier mutations are exercised: missing terminator, unresolved branch target, undefined register, duplicate register definition, Load pointee/result mismatch, Store pointee/value mismatch, non-Boolean CondBr condition, Ret type mismatch and invalid struct-field offset.

### Exact-head Windows Server 2022 qualification — implementation revision `2bee297...`

All four workflow runs checked out and verified the exact source SHA `2bee297ae89d98e21e3ca3dafa9350974e82e055`; all completed SUCCESS:

| Event | Workflow | Run |
|---|---|---:|
| push | Stage 7A / 7B / 7C / 7D | 51327753609 |
| pull_request | Stage 7A / 7B / 7C / 7D | 51327764438 |
| push | M1–M6 + stack/unwind + ABI + Stage 7A–7D | 51327753629 |
| pull_request | M1–M6 + stack/unwind + ABI + Stage 7A–7D | 51327764548 |

Recorded regression counts from the full cumulative push and PR workflows: M1–M6 83/83; large-frame stack probe/unwind 6/6; RBX/nonvolatile Win64 ABI 24/24; typed Win64 ABI planner 61/61; Stage 7A 23/23; Stage 7B 39/39; Stage 7C 70/70; Stage 7D 15/15; source-encoding checks 6/6. This is 321 functional/regression assertions plus 6 encoding meta-tests (327 total checks across the listed suites). The standalone Stage 7A workflow also completed 23/23 + 39/39 + 70/70 + 15/15, with its independent Stage 7D step passing 15/15.

### Stage 7D raw artifact and PE audit

- Push artifact: `stage7d-typed-cfg-ir-2bee297ae89d98e21e3ca3dafa9350974e82e055.zip`, artifact ID `17661170267`, 44,052 bytes, SHA-256 `c3b616ba925ef6114869b4d8c46757d59f3ac965f0f3928223ad62d85d01b69f`.
- The archive contains 17 members: 3 executable outputs, 3 deterministic IR JSON dumps, 9 mutation inputs, a valid-injection JSON and the test evidence manifest. Manifest: 15 passed, 0 failed.
- Independently parsed all 3 raw PE files. Sizes: 6,144 / 6,656 / 7,168 bytes. Each has MZ and PE signatures, AMD64 machine `0x8664`, PE32+ magic `0x20B`, exactly six sections `.text/.rdata/.idata/.reloc/.pdata/.xdata`, and a populated exception directory at RVA `0x5000` containing 2 / 3 / 2 twelve-byte RUNTIME_FUNCTION rows respectively. The in-workflow PE verifier and native runtime output checks also passed.
- Executable SHA-256 values recorded in the manifest and independently recomputed from ZIP payloads:
  - `01-NestedControlFlow.sharnou`: `B0D184E073D47959726A92E2ADAD0BD557EC127EF31C77F59D6DCFD3CD63FBE0`
  - `02-StructPointerCalls.sharnou`: `B1DB28EA2A7E038BBAD689093DE9F8282B2BA67A5AF0A34AEF2ECF1C4DCB5412`
  - `03-SliceTypedCalls.sharnou`: `45F67C69CD5A426D1B0BCAD8A66BCCE2D8B34FAA5CAF77B491AE9E70B245DD83`
- Runtime expected output checks: `33`; `13 / 33 / 13`; and `30 / 2 / 20` respectively. All three passed.

### Architecture boundary / governance

This increment establishes a typed CFG representation and mandatory pre-codegen verification, while the current native instruction-selection bridge still reuses preserved AST actions inside IR blocks. CFG block ordering and terminators are IR-driven and the verifier runs before x64 emission, but this increment does **not** claim a fully instruction-by-instruction IR-native x64 backend. That remaining backend conversion is explicit follow-on engineering work and must be qualified separately.

The preceding 7C-2B session-state note said not to start 7D without acceptance. The owner subsequently gave an explicit instruction on 2026-12-23 authorizing Increment 7D-1; this execution followed that later instruction. Automated technical evidence is PASS on the implementation revision above. **Owner acceptance is still PENDING; disposition remains DEFER / NOT OWNER-ACCEPTED.** Keep PR #277 open and draft. Do not merge, promote, release or modify the default branch. The documentation-bearing follow-up commit triggers its own push and PR workflows; its exact-head run IDs and final branch SHA are recorded in the latest Issue #8 update after those runs complete.



## Increment 7D-1 — pointer-store guard verifier hardening and final code-bearing qualification (2026-12-23)

**Code-bearing head:** `895c49dcbc6062ab6c1d136fe00a76bc1ca097c2` on `milestone-7d-typed-ir-verifier-20261223`.  
**Parent stack base:** `749fb7ab51dbc1f4352376cff3d8bb29c5650951` on `milestone-7c-pointers-slices-ownership-20261223`.  
**PR:** #277 remains OPEN / DRAFT / UNMERGED, targeting the exact base above.

### Verifier correction

- Fresh source review found that the original `Store` verifier trusted `PointeeStore` / `Guarded` metadata without proving a matching executable `NullCheck` instruction.
- Added `Test-IRAddressHasGuard`: pointer stores now require a matching preceding `NullCheck` for dereference-derived addresses; the check recursively traces `FieldAddr` bases, while stack `Alloca` and independently bounds-verified `IndexAddr` addresses retain their valid cases.
- Added a tenth adversarial mutation that removes the `NullCheck` immediately preceding a pointer-store and verifies rejection through `-VerifyIRJsonPath` with no output EXE.
- Two intermediate hardening attempts were rejected by live Windows CI (guard-order scan and StrictMode metadata access); both were corrected before this code-bearing head. Do not treat those intermediate commits as qualified.

### Exact-head Windows Server 2022 qualification

All four required workflows checked out and verified exact source SHA `895c49dcbc6062ab6c1d136fe00a76bc1ca097c2`, and completed SUCCESS:

| Event | Workflow | Run |
|---|---|---:|
| push | Stage 7A–7D | 51333767533 |
| pull_request | Stage 7A–7D | 51333779254 |
| push | M1–M6 + stack/unwind + ABI + Stage 7A–7D | 51333767472 |
| pull_request | M1–M6 + stack/unwind + ABI + Stage 7A–7D | 51333779462 |

The cumulative push and PR logs independently report M1–M6 **83/83**, stack/unwind **6/6**, RBX/nonvolatile ABI **24/24**, typed ABI planner **61/61**, Stage 7A **23/23**, Stage 7B **39/39**, Stage 7C **70/70**, Stage 7D **16/16**, and source encoding **6/6**: **322 functional/regression assertions plus 6 encoding checks**. Both standalone Stage 7A workflow events also passed the full 7A–7D combined runner and the independent Stage 7D step, with **16/16** Stage 7D cases.

### Raw PE / IR artifacts

- Stage 7A push artifact ID `17663400764`, 47,318 bytes, SHA-256 `1b0ff433f6eb8660fc9b8bb239aa9fb9e80b1f0b9a616d1b84050625a4425a97`; PR artifact ID `17662322451`, 47,318 bytes, SHA-256 `b01b312da2793cd7d6fd8061417cfacef3f8e6dff88edab4ca370f9588c84afb`.
- Cumulative push artifact ID `17662891983`, 47,318 bytes, SHA-256 `121376f5a88f33cc7c39f463e3a8cbfc6f884750698a624ef3a3daf0ce06da52`; cumulative PR artifact ID `17661784135`, 47,318 bytes, SHA-256 `8e2921d6f4d5eae1e9ec61410b2ad7d37bbc1b5788b8dadb9c068604078c7ec5`.
- Each cumulative archive contains 18 members: 3 native PE files, 3 IR dumps, 10 malformed mutation JSONs, the valid injection JSON and evidence manifest. The push/PR archives have identical member names and byte-identical member payloads. Both manifests report **16 passed / 0 failed**.
- Independently parsed all three PE payloads from both cumulative archives. Sizes: **6,144 / 6,656 / 7,168 bytes**. Each is MZ/PE, AMD64 `0x8664`, PE32+ `0x20B`, with exactly `.text/.rdata/.idata/.reloc/.pdata/.xdata`. Exception directory RVA `0x5000` contains **2 / 3 / 2** 12-byte RUNTIME_FUNCTION entries; function ranges map to `.text`, unwind references map to `.xdata`, and Version 1 UNWIND_INFO records are present. PE SHA-256 values match the evidence manifest:
  - nested control flow: `b0d184e073d47959726a92e2adad0bd557ec127ef31c77f59d6dcfd3cd63fbe0`
  - struct/pointer/calls: `b1db28ea2a7e038bbad689093de9f8282b2ba67a5af0a34aef2ecf1c4dcb5412`
  - slice/typed calls: `45f67c69cd5a426d1b0bcad8a66bcce2d8b34faa5caf77b491ae9e70b245dd83`
- Native runtime outputs remain `33`, `13 / 33 / 13`, and `30 / 2 / 20`; all passed. Push/PR IR JSON dumps are byte-identical, supporting deterministic serialization on this exact source revision.

### Architecture and governance boundary

The CFG and terminators are IR-driven and the verifier runs before machine-code buffer initialization. The x64 instruction-selection bridge still reuses preserved AST actions within IR blocks; this increment does **not** qualify per-op typed-IR-native x64 code generation. That remains a separate follow-on increment. Automated qualification is PASS on the exact code-bearing head above; **owner acceptance remains PENDING / DEFER**. Keep PR #277 OPEN / DRAFT / UNMERGED. No merge, promotion, release, or default-branch modification.



## Increment 7D-2 — Pure typed-IR-native x64 codegen preflight (2026-12-23)

**Branch:** `milestone-7d-ir-native-codegen-20261223`  
**Exact parent:** `milestone-7d-typed-ir-verifier-20261223` at `23c248dd575bcd12c8018003e638385d59951143`  
**Draft PR:** #278, OPEN / DRAFT / UNMERGED; target is the exact parent branch above.

### Completed preflight and CI wiring

- Read `AI_START_HERE.md`, `Docs/AI-SESSION-STATE.md`, `Docs/AI-DEVELOPMENT-PLAN.md`, `Docs/AI-ISSUE-REGISTER.md`, and `README.md` from exact 7D-1 HEAD `23c248dd575bcd12c8018003e638385d59951143`.
- Confirmed the new branch was created directly from that SHA and was fresh at creation.
- Added `milestone-7d-ir-native-codegen-20261223` to both `.github/workflows/stage7a-control-flow.yml` and `.github/workflows/milestone6-baseline.yml` push and pull_request triggers.
- Opened Draft PR #278 immediately after the first branch push. PRs #270–#277 and the default branch were not modified.
- The workflow-wiring-only head `90588387745f78508c2191673857ddb43f506059` completed all four Windows Server 2022 runs successfully:
  - Stage 7A–7D push 51338620849; pull_request 51338628372.
  - Cumulative M1–M6 / Win64 ABI / Stage 7A–7D push 51338620851; pull_request 51338628373.
- The cumulative logs show the existing baseline passed: M1–M6 83/83; stack/unwind 6/6; RBX ABI 24/24; typed ABI planner 61/61; Stage 7A 23/23; Stage 7B 39/39; Stage 7C 70/70; Stage 7D 16/16; encoding 6/6.

### Implementation gate — not yet delivered

A fresh read of `Stage0/SharnouCompiler.ps1` shows that 7D-1 still has the AST replay bridge in `Emit-IRFunction`:
- It iterates `$b.Actions` and invokes `Emit-IRAction`, which routes to `Emit-Statement`.
- The `CondBr` selector evaluates `$t.AstCondition` through `Emit-IntegerExpression`.
- The `-CompileIRJsonPath` parameter and a source-free IR-to-PE link path do not exist at this head.

The serialized IR omits those AST action/condition objects, so the current dump is not yet a lossless input to the actual existing emitter. A pure backend must first make all semantic operations and runtime/import dependencies explicit in the verified IR, resolve eager `LogicalAnd` / `LogicalOr` lowering into correct short-circuit CFG semantics, reconstruct function/struct ABI and frame-layout inputs from IR, and implement every emitted opcode plus the required external/runtime calls. Merely adding a sidecar selector while the normal compiler still dispatches through AST would not satisfy 7D-2.

No compiler source, IR schema, selector, or Stage 7D test changes are claimed at this preflight head. In particular, `-CompileIRJsonPath` is **not implemented**, and no IR-only PE has been produced or audited. The four green runs above prove only that branch trigger wiring preserves the existing 7D-1 baseline; they do not qualify pure IR code generation.

**Disposition: DEFER / NOT IMPLEMENTED / NOT OWNER-ACCEPTED.** Keep PR #278 OPEN / DRAFT / UNMERGED. No merge, promotion, release, or default-branch change. Do not describe 7D-2 as technically qualified until the source-free compile, pure selector, expanded mutation/runtime tests, exact-head four-workflow evidence, and raw PE inspection all pass.


## Increment 7D-2 — SharnouIR v2 foundation / native backend still deferred (2026-12-23)

**Branch:** `milestone-7d-ir-native-codegen-20261223`  
**Exact parent/base:** `milestone-7d-typed-ir-verifier-20261223` at `23c248dd575bcd12c8018003e638385d59951143`  
**Code-bearing revision:** `89b5670c373fc7177daee804189307f36807db40`  
**PR #278:** OPEN / DRAFT / UNMERGED; 29 commits ahead / 0 behind the exact parent. Default branch and PRs #270–#277 remain untouched.

### Phase A — partial schema and serialization progress

- The branch contains the SharnouIR.v2 module tables: target descriptor, `Structs` / `StructLayouts`, `StringLiterals`, `ReadOnlyData`, and Win64 `RuntimeImports`. Function records carry name/entry flag, parameters and their Win64 register/stack locations, return type, sret flags and hidden-result layout, frame size, local slots, virtual-register frame slots, and basic blocks with typed instructions and terminators.
- `Get-IRDump` serializes `BasicBlocks` and typed terminators without serializing `BasicBlockIR.Actions` or `AstCondition`. Five standalone source fixtures now exercise nested control flow, structs/fields/pointers, slices and bounds checks, string/read-only-data pooling, and sret struct calls.
- Fixed a concrete sret serialization defect in commit `17e66f72a91e2a7c06f4112807fc11b1f332669b`: the dump now explicitly materializes the hidden-result ABI descriptor (kind, type, size/alignment, caller slot/frame offset, and RCX passing convention). The fifth positive fixture and the corresponding descriptor mutation now pass.
- **Phase A is not complete:** the internal builder still retains `Actions` and `AstCondition`; `Lower-IRExpr` still represents logical operators as `LogicalAnd` / `LogicalOr` instructions rather than explicit short-circuit CFG edges. The captured nested-control-flow IR still contains a `LogicalAnd` instruction. The JSON omits AST payloads, but the emitter still depends on them (see Phase B).

### Phase B — not implemented

- `Emit-IRFunction` still loops over `$b.Actions` and calls `Emit-IRAction`; that bridge invokes the AST statement/expression emitters. Its `CondBr` case still evaluates `$t.AstCondition` through `Emit-IntegerExpression`, rather than selecting directly from the verified condition register.
- The compiler parameter list has no `-CompileIRJsonPath` option and there is no source-free IR-to-six-section-PE path. `-VerifyIRJsonPath` is verifier-only: it reconstructs struct verifier metadata, calls `Verify-SharnouIR`, and explicitly returns before code generation/linking.
- Accordingly, **none of the five positive executables in this evidence set was compiled from IR JSON**. They were produced by the ordinary `.sharnou` source path while dumping IR. No IR-only executable exists to audit.

### Phase C — exact-head regression evidence (existing source path only)

At code-bearing head `89b5670c373fc7177daee804189307f36807db40`, all four Windows Server 2022 workflows checked out and verified that exact source SHA, then completed SUCCESS:

| Event | Workflow | Run |
|---|---|---:|
| push | Stage 7A–7D | 51349125161 |
| pull_request | Stage 7A–7D | 51349136021 |
| push | cumulative M1–M6 / stack-unwind / Win64 ABI / Stage 7A–7D | 51349125054 |
| pull_request | cumulative M1–M6 / stack-unwind / Win64 ABI / Stage 7A–7D | 51349136391 |

Cumulative Windows logs report M1–M6 83/83, stack/unwind 6/6, RBX/nonvolatile ABI 24/24, typed ABI planner 61/61, Stage 7A 23/23, Stage 7B 39/39, Stage 7C 70/70, Stage 7D 28/28, and source-encoding policy 6/6: **334 functional/regression assertions plus 6 encoding checks (340 total records)**. Stage 7D reports 28/28 in both the standalone and cumulative lanes. Its five positive source cases assert exact stdout and exit status: `33`; `13 / 33 / 13`; `30 / 2 / 20`; `IR-native`; and `17 / 29`. Twenty adversarial JSON mutations reject before an output executable is emitted through the existing verifier-only injection path. These are not compile-from-IR tests.

### Raw artifacts inspected

All cumulative push and pull_request artifact archives were downloaded and independently audited. Each corresponding push/PR archive pair has identical member names and byte-identical member payloads.

| Evidence | Push artifact (ID; ZIP SHA-256) | PR artifact (ID; ZIP SHA-256) |
|---|---|---|
| Stage 7D IR + PE | 17669926163; `216233da86cb72949a5476331b45bb599b124289b67cb1d243045971c3d2c60a` | 17670461052; `c7fc62593bf43d576f0a8bd9a15232013ac796bffd39e38d7af673eed26944fc` |
| Stage 7C PE | 17669896177; `4fa77f8fd29b520f8d3cd0f70f10cf6aea35f0dfbda2b924822073017779f307` | 17668958333; `0663e61c389062c7e69675a58f1338763ccd9196b49022f84a4763302dd6f6b6` |
| Stage 7B PE | 17669447066; `14ebef770d3e21ca03ef0d128c42a1c5e26a2231e4ee15a24762899297bba477` | 17669477524; `067696300e1ed0d11cd0693836ce1923959c256966a908c0434be7db02fa639f` |
| Win64 ABI PE | 17668868074; `c50785afd44d60569ac1ccc76795bda75007c2d1ca85f0d70c2d72735bdafb79` | 17669289194; `82caafebd22713d9bb82dfcac09b3c2f43b982d3e4a22ef1125cab9c3f140c9e` |

- Stage 7D archives contain 32 members: five source-compiled PEs, five IR JSON dumps, 20 mutation JSONs, valid injection JSON, and the evidence manifest; manifest = 28 passed / 0 failed. ZIP sizes are 199,606 bytes each.
- Independently audited **54 raw PE images** across Stage 7D (5), Stage 7C (42), Stage 7B (5), and Win64 ABI/stack-probe (2). Each is AMD64 PE32+ with exactly `.text/.rdata/.idata/.reloc/.pdata/.xdata`; imports map to `.idata`, base relocations map to `.reloc` and include DIR64 entries, and exception-directory records map through `.pdata` to Version 1 unwind records in `.xdata`. The stack-probe image is 193,024 bytes. The PE evidence is from the existing source compiler path, not IR JSON compilation.

### Disposition and remaining gate

**DEFER / PARTIAL FOUNDATION ONLY / NOT 7D-2 QUALIFIED / NOT OWNER-ACCEPTED.** The successful Windows runs and PE audit qualify the current SharnouIR.v2 serialization/verifier additions as regression-safe on the code-bearing revision; they do not qualify the requested pure IR backend. Still required: true short-circuit CFG lowering; complete typed operation coverage without AST replay; an instruction selector that only consumes `BasicBlockIR.Instructions` and terminators; `-CompileIRJsonPath` with type/layout/runtime reconstruction and mandatory verification before PE emission; positive source-free compile/run tests and malformed compile-from-IR rejection; then exact-final-head four-workflow CI and raw IR-only PE inspection. Keep PR #278 OPEN / DRAFT / UNMERGED. Do not create/promote the next milestone until these gates are met.

The documentation-only follow-up head is requalified separately; its exact SHA, four run IDs and artifact digests are recorded in the latest PR #278 / Issue #8 status update.


## Increment 7D-2 — exact branch-head evidence revalidation (2026-12-23 — exact-head audit)

- **Live branch:** `milestone-7d-ir-native-codegen-20261223`. The supplied starting SHA `658d201be30c17cbc50d2d6d082d7ea5ce02199a` is not the current branch tip. The actual GitHub branch ref is `b6bc8bb69392f359f5088f0d90875f471e036ca5`; it is a descendant of the supplied SHA. No reset, branch recreation, default-branch write, or PR #270–#277 write was performed.
- **PR #278:** OPEN / DRAFT / UNMERGED; base `milestone-7d-typed-ir-verifier-20261223` at `23c248dd575bcd12c8018003e638385d59951143`.
- **Exact-head Windows Server 2022 runs at `b6bc8bb69392f359f5088f0d90875f471e036ca5`:**
  - Stage 7A–7D push: [51352420366](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51352420366), job 158651200337 — SUCCESS.
  - Stage 7A–7D pull_request: [51352451013](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51352451013), job 158651300171 — SUCCESS.
  - Cumulative M1–M6 / stack-unwind / Win64 ABI / Stage 7A–7D push: [51352420250](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51352420250), job 158651200853 — SUCCESS.
  - Cumulative M1–M6 / stack-unwind / Win64 ABI / Stage 7A–7D pull_request: [51352450930](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51352450930), job 158651300662 — SUCCESS.
  - Each job log records checkout and exact-source verification of `b6bc8bb69392f359f5088f0d90875f471e036ca5`. Cumulative results: M1–M6 83/83; stack probe/unwind 6/6; RBX/nonvolatile ABI 24/24; typed ABI planner 61/61; Stage 7A 23/23; Stage 7B 39/39; Stage 7C 70/70; Stage 7D 28/28; source encoding 6/6. Total: 334 functional/regression assertions plus 6 encoding checks.
- **Stage 7D artifact audit:** push artifact 17671850325 (199,606 bytes; ZIP SHA-256 `21be009a09824103a8efb36e7e9ee49afba9a4d25f760e73c5511e4a370d310c`); pull_request artifact 17670604840 (199,606 bytes; ZIP SHA-256 `930401ef5c2666d6ef3b2a814d48a47ecb580224a1ff96fbd282e8c508bd367e`). Both archives have the same 32 member names and every member payload is byte-identical. The manifest reports 28/28 and hashes for all five PE files and five IR JSON files recompute to the manifest.
- **Raw PE case-by-case inspection:** all five positive executables are AMD64 PE32+, each has exactly `.text/.rdata/.idata/.reloc/.pdata/.xdata`; import directory maps to `.idata`, base-relocation directory to `.reloc`, and exception directory to `.pdata`. The `.pdata` rows reference code ranges in `.text` and Version 1 unwind records in `.xdata`. Each file also passes the repository `Tools/SharnouPEVerify.ps1` in CI. Source-path outputs are `33`, `13\n33\n13`, `30\n2\n20`, `IR-native`, and `17\n29`.
- **Evidence boundary:** these are still the ordinary `.sharnou` source-path executables. The five JSON dumps and the 20 adversarial mutation JSONs are present, but there is no IR-only executable in either archive. Mutations are exercised through `-VerifyIRJsonPath`, which verifies and returns before code generation.
- **Fresh source audit:** the module JSON already carries `StructLayouts`, `StringLiterals`, `ReadOnlyData`, 31 Win64 runtime-import descriptors, and function-level parameter/ABI, return/sret, frame, local/register slot and basic-block metadata. However, the builder still retains `BasicBlockIR.Actions` and `AstCondition`; statement actions are not all represented by instruction streams; logical `&&` / `||` still lower as eager `LogicalAnd` / `LogicalOr` ops rather than short-circuit CFG; and the vocabulary remains legacy ops such as `Const`, `Param`, `Alloca`, `Compare`, `CallDirect`. `Emit-IRFunction` still calls `Emit-IRAction` / `Emit-Statement` and evaluates `AstCondition` through `Emit-IntegerExpression`. The compiler has no `-CompileIRJsonPath` parameter or source-free IR-to-PE route.
- **Disposition:** DEFER / metadata foundation and current source-path regression baseline only / Phase A semantic lowering incomplete / Phase B not implemented / not owner-accepted. The four green workflows and five PE audits do not qualify IR-native codegen. No successor milestone is generated because the current implementation gate has not passed. Keep PR #278 OPEN / DRAFT / UNMERGED.
- This entry records a repository/evidence audit and governance update only. No compiler implementation, tests, examples, workflow logic, or generated executable was changed in this audit.


## Increment 7D-2A — lossless Stage 7D semantic IR and source-free x64 compile (2026-12-23)

**Code/test head:** `3e9038181b05ef0e0ff595d5513f4c0ff26c81f3`  
**Branch:** `milestone-7d-ir-native-codegen-20261223`  
**PR #278:** OPEN / DRAFT / UNMERGED; exact base remains `milestone-7d-typed-ir-verifier-20261223` @ `23c248dd575bcd12c8018003e638385d59951143`.

### Delivered

- Added recursive short-circuit CFG lowering for `&&` and `||`. Conditional `if` / `while` lowering branches on typed Boolean virtual registers; logical values use explicit short-circuit, RHS and merge blocks with a typed `Phi`. Eager `LogicalAnd` / `LogicalOr` instructions are no longer emitted and the verifier rejects them.
- The five Stage 7D IR dumps are self-contained for their fixture programs. A recursive audit of every JSON dump found **zero** `Actions` or `AstCondition` properties. Every serialized `CondBr` references a `Reg` value whose ID matches `%vN` and whose type is `Boolean`. The nested-control-flow dump has 14 conditional branch terminators, all satisfying that typed-register contract.
- The JSON includes the existing SharnouIR.v2 target, `StructLayouts`, `StringLiterals`, `ReadOnlyData`, `RuntimeImports`, per-function parameter/Win64 argument metadata, return/sret descriptors, frame size, local slots, register spill slots and basic blocks. The Stage 7D fixture instruction streams cover arithmetic/comparison/casts, nested branches/loops, print and string constants, aggregate initialization and field access, typed pointer null guards, slice allocation/range/bounds/length/indexing, direct calls and sret calls.
- Added `-CompileIRJsonPath <path> -OutputExe <path>`. This route loads only the JSON document, reconstructs module struct layouts, calls `Verify-SharnouIR` before machine-code buffer initialization, then dispatches to `Emit-IRModuleFromInstructions` / `Emit-IRFunctionFromInstructions`. The dedicated selector consumes instructions, terminators and serialized layout/slot/pool/runtime metadata. It does not call `Emit-IRAction`, `Emit-Statement`, or `Emit-IntegerExpression`; it does not consume `Actions` or `AstCondition`.
- The IR selector uses the existing AMD64 Win64 instruction/PE infrastructure: 32-byte shadow space, register and stack argument placement, hidden sret pointer, stack probing, fixups, six PE sections and unwind metadata. The IR frame temp allocator now starts after the serialized virtual-register spill area. The SliceMake selector explicitly transfers its computed length to EDX before writing the fat descriptor.
- The existing source compiler path remains unchanged in its code-generation behavior and remains the reference path. The new compile mode is a separate route; the test invokes a fresh PowerShell child process with `-CompileIRJsonPath` and `-OutputExe` only (no `.sharnou` argument).

### Windows Server 2022 exact-head qualification

All four workflows checked out and verified the exact code/test HEAD `3e9038181b05ef0e0ff595d5513f4c0ff26c81f3`; each job completed SUCCESS:

| Event | Workflow | Run / job | Result |
|---|---|---|---|
| push | Stage 7A–7D | [51370414759](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51370414759) / 158713508032 | SUCCESS |
| pull_request | Stage 7A–7D | [51370437592](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51370437592) / 158713590014 | SUCCESS |
| push | cumulative M1–M6 / stack-unwind / Win64 ABI / Stage 7A–7D | [51370414589](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51370414589) / 158713507701 | SUCCESS |
| pull_request | cumulative M1–M6 / stack-unwind / Win64 ABI / Stage 7A–7D | [51370437514](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51370437514) / 158713590383 | SUCCESS |

Cumulative Windows totals: M1–M6 **83/83**; stack probe/unwind **6/6**; RBX/nonvolatile ABI **24/24**; typed Win64 ABI planner **61/61**; Stage 7A **23/23**; Stage 7B **39/39**; Stage 7C **70/70**; Stage 7D **34/34**. Total: **340 functional/regression assertions + 6 source-encoding checks**. The Stage 7D standalone and cumulative jobs each report 34/34, with no failures.

### Source-free IR runtime and malformed-input tests

- Each of the five Stage 7D fixtures is first compiled through the source path and dumped using `-EmitIRPath`. A separate child PowerShell process then compiles only that JSON through `-CompileIRJsonPath`; each resulting executable passes `Tools/SharnouPEVerify.ps1` and runs with matching stdout and exit status:
  - nested control flow: `33`
  - structs, typed pointers and calls: `13\n33\n13`
  - `Slice<Int64>`: `30\n2\n20`
  - string literal pool: `IR-native`
  - sret struct call: `17\n29`
- Twenty malformed IR mutations are now submitted through `-CompileIRJsonPath`, not just the verifier-only injection mode. All 20 fail with a nonzero child-process exit, a diagnostic and no output EXE. The verifier-only valid-injection test remains as a separate verifier unit test.
- Stage 7D evidence manifest: `sharnou.stage7d.self-contained-ir.v2`, **34 passed / 0 failed / 34 total**; includes five source PEs, five IR-only PEs, five serialized IR JSON files and 20 mutation JSONs.

### Artifact and raw PE audit

All four Stage 7D artifact archives are 223,563 bytes and contain 37 members. For each event pair (push vs pull_request), all 37 member names and every corresponding member payload are byte-identical.

| Artifact | ID | ZIP SHA-256 |
|---|---:|---|
| Stage 7A–7D push | 17679585252 | `6227db5559a91c4c0489df3691d132a7928e685cca0d71faafa2de80f61edcb0` |
| Stage 7A–7D pull_request | 17677164802 | `8e201d7501f03f4df44ec218810f997457f0a513f911ba68f5a0628b7a5f5268` |
| Cumulative push | 17679126099 | `535a5eceafd3925be7681eb8e70c359f3e0cf68c576e63c80ffffe1bf5944340` |
| Cumulative pull_request | 17678342307 | `1be9e0f34faab1ae5337b274d14d8f0aa95501b799e689470e26bd8ea15b74db` |

The manifest's SHA-256 and byte-length bindings were independently recomputed for all five source executables, all five IR executables and all five JSON dumps; all 15 bindings match.

All five raw IR-only executables were independently parsed as AMD64 PE32+ with exactly `.text/.rdata/.idata/.reloc/.pdata/.xdata`. For every image:
- import directory maps to `.idata` (9 import descriptors, 31 named API imports);
- base-relocation directory maps to `.reloc` and contains DIR64 (type 10);
- exception directory maps to `.pdata`; every RUNTIME_FUNCTION code range maps to `.text`;
- referenced unwind records map to `.xdata` and have Version 1 unwind headers.

The IR PE sizes and RUNTIME_FUNCTION row counts are: 7,680 B / 2; 7,680 B / 3; 8,192 B / 2; 6,144 B / 2; and 6,656 B / 2. All five are present in both byte-identical push/PR payload pairs and passed the repository PE verifier during Windows execution.

### Scope and disposition

**Technical qualification PASS for the requested 7D-2A Stage 7D fixture scope; owner acceptance remains PENDING.** PR #278 remains OPEN / DRAFT / UNMERGED. Do not merge, promote, release or change the default branch.

The AST-free contract applies to the dedicated JSON-to-PE selector. For regression safety, the pre-existing source-mode emitter remains the compatibility path; the IR builder still has transient in-memory action/AST fields for that source path, but the serialized JSON projection excludes them and the dedicated IR selector does not consume them. This qualification is limited to the operations covered by the five Stage 7D fixtures; it does not claim general IR-native support for every builtin/intrinsic, arbitrary Win64 API call opcode, string concatenation/substring, or unbounded future language operation. Those are appropriate explicit follow-on coverage, not silently accepted scope.

No default-branch files and no PRs #270–#277 were modified. No successor branch/PR was created; owner review of 7D-2A remains the gate before defining 7D-2B.


## Increment 7D-2A — extended short-circuit value and Ptr<Struct> fixture coverage (2026-12-23)

- **Implementation/test HEAD:** `31ac1de1711cbf8ac603d84c92a54805f551aff5`, parent `c9c52b9108f05b6506e5714cc2711602a1fa3b96`. Existing source-mode codegen and JSON-native selector were not changed; this is a fixture/test expansion.
- Expanded `01-NestedControlFlow.sharnou` with a side-effecting `mark(Ptr<Int32>): Boolean` function and two logical-value initializers: `false && mark(&sentinel)` and `true || mark(&sentinel)`. The exact output now includes sentinel `0` before nested-control-flow result `33`, demonstrating the RHS calls are skipped. Test assertions require Boolean `Phi` results and both retained RHS call sites in IR.
- Expanded `02-StructPointerCalls.sharnou` with direct struct field mutation, `Ptr<Pair>` creation, `pairPointer->y` field read/write, and output checks. The expected exact output is `13\n22\n35\n13`. Test shape assertions require Pair.y FieldAddr operations, PointeeStore operations, and NullCheck instructions.
- `Tests/Test-Stage7D.ps1` still performs source-mode reference compilation, emits the five IR JSONs, then runs each JSON-only compile in a separate child PowerShell process with no source file. It additionally asserts the new Phi and pointer-to-struct lowering shapes; the same 20 malformed-IR compile-path mutations remain.
- **Qualification state at this documentation edit:** the four exact-head Windows Server 2022 workflows for implementation/test HEAD `31ac1de...` had not yet been observed. Do not treat this expansion as qualified until push and pull_request Stage 7A–7D and cumulative M1–M6/ABI/7A–7D all report SUCCESS on an exact final checkout, and the new IR executables / raw PE artifacts are inspected.
- Prior 7D-2A qualification at `c9c52b9...` (34/34 Stage 7D; 340 cumulative functional checks plus 6 encoding checks) remains valid for its earlier five-fixture content, not a substitute for requalification of this extension.
- PR #278 remains OPEN / DRAFT / UNMERGED; no default-branch or PR #270–#277 changes. No successor milestone is created.


## Increment 7D-2A — Alloca pointer materialization fix and runtime regression (2026-12-23)

- **Current implementation fix:** `6b76bd87f1877349c71800b53a989e78a34ec543`, parent `5224db198223abfae37e118198851599516ee762`.
- Expanded Stage 7D test evidence identified a real AST-free emitter defect: `Emit-IRLoadValueRax` treated an `Alloca` pointer result as the bytes stored in its local slot. An `Alloca` is an address-valued `Ptr<T>`; this produced an invalid pointer for `&local` values passed through the internal call ABI and for `Ptr<Struct>` bases.
- Corrected the selector so `Emit-IRLoadValueRax` detects `Alloca` definitions and delegates to `Emit-IRAddressRax`, which returns the local address (or loads the caller-provided address for `IndirectParameter` storage). Normal `Load` instructions continue to read stored pointer values from their spill slots.
- The nested-control fixture now also performs a real, non-short-circuited `mark(&sentinel)` call after the `false && mark(...)` and `true || mark(...)` checks. Its exact output is now `1\n33`: the sentinel increments once, proving both skipped RHS calls are suppressed and the direct typed-pointer call receives a valid local address.
- The expanded struct/pointer fixture exercises direct struct field assignment plus `Ptr<Pair>` `pairPointer->y` read/write. Its exact output is `13\n22\n35\n13`.
- Test harness hardening: the optional `PointeeStore` metadata probe is now property-safe under PowerShell strict mode. The earlier `if.else` family failure was downstream from the struct fixture failing shape validation before being added to the positive-module set.
- **Prior failing evidence retained:** at head `d7250fa84c9d838679fa5364c8de116b5df51486`, push and pull_request Stage workflows failed. The first attempt exposed the optional metadata-property test bug; the subsequent run reached JSON-only runtime and exposed access violation `-1073741819` after the first struct/pointer output line. These runs are not acceptance evidence.
- **Qualification state:** exact four-workflow Windows Server 2022 rerun and raw artifact inspection for the fixed implementation are PENDING. The next final documentation-bearing head must have Stage 7A–7D push/PR and cumulative M1–M6/ABI/7A–7D push/PR all SUCCESS, including successful direct pointer calls and Ptr<Struct> arrow read/write from IR-only executables.
- PR #278 remains OPEN / DRAFT / UNMERGED. Default branch and PRs #270–#277 remain untouched. No successor milestone is generated.


## Increment 7D-2A — final pointer materialization correction before requalification (2026-12-23)

- **Current implementation/test head:** `226c32aa59d3f3fdfb37212ae79966f397346021`, on the existing branch; PR #278 remains OPEN / DRAFT / UNMERGED.
- Expanded fixture tests uncovered a second pointer-value emission defect after the first `Alloca` load correction. `Alloca` results represent the address of local storage. The IR emitter must preserve that meaning both when reading an Alloca-backed pointer as an expression and when copying an Alloca-backed pointer into a pointer local.
- The selector now has both paths:
  - `Emit-IRLoadValueRax` recognizes an `Alloca` definition and obtains its local/indirect-parameter address through `Emit-IRAddressRax`.
  - `Emit-IRCopyValueToAddress` recognizes a pointer value defined by `Alloca` and writes the address itself into the destination pointer local. Non-Alloca pointer values continue to copy from their virtual-register spill slot.
- Expanded source fixtures/tests: the nested fixture evaluates `false && mark(&sentinel)` and `true || mark(&sentinel)`, then one direct `mark(&sentinel)`; expected output `1\n33` proves short-circuit suppression plus successful direct pointer argument passing. The struct fixture covers direct `Pair.y` mutation and `Ptr<Pair>` arrow field read/write; expected output `13\n22\n35\n13`.
- Strict-mode test predicate now checks optional `PointeeStore` metadata property presence before reading it.
- **Prior failing runs, explicitly not qualification:** head `d7250fa...` failed due unsafe optional metadata property access; head `5224db...` passed source fixtures but the JSON-only Pair pointer fixture exited `-1073741819` after printing `13`, identifying the remaining Alloca-pointer copy defect. The current fix is intended to correct that exact fault.
- **Qualification state:** final exact-head four-workflow Windows rerun and raw artifact inspection are PENDING. The runs must verify checkout `226c32...` or a later final documentation-bearing descendant and demonstrate both expanded outputs from IR-only executables. No new technical PASS is claimed until those outputs are observed.
- The original 7D-2A 34/34 qualification at `3e903818...` and its documentation descendant `c9c52b9...` remains valid for the original fixture versions only. The expanded fixture scope is not yet qualified.
- Keep PR #278 OPEN / DRAFT / UNMERGED. No default-branch or PR #270–#277 changes. No successor milestone generated.


## Increment 7D-2A — expanded IR-native backend qualification (code/test head 2026-12-23)

**Implementation/test HEAD:** `27c32768055daa383b9a023b44753d2fb91c97e9` (direct descendant of the live 7D-2A branch; no new branch). PR #278 remains OPEN / DRAFT / UNMERGED.

### Semantic IR and JSON-native backend

- The five Stage 7D fixtures now exercise nested loops and conditionals, logical value expressions with actual side effects, direct struct field mutation, scalar and struct pointers, pointer-arrow field read/write, slices/bounds, strings, typed calls and sret returns.
- The logical fixture evaluates `false && mark(&sentinel)`, `true || mark(&sentinel)`, then one direct `mark(&sentinel)`; expected exact output is `1\n33`. The Boolean Phi results and both short-circuit skip paths are present in the JSON; the direct pointer call proves local-address argument passing works.
- The struct/pointer fixture mutates `Pair.y` directly and via `Ptr<Pair>` arrow access; expected output is `13\n22\n35\n13`.
- Fixed both Alloca pointer materialization paths: `Emit-IRLoadValueRax` now selects the address for an Alloca value, and `Emit-IRCopyValueToAddress` stores the address—not the first bytes at that address—when the pointer source is an Alloca. The strict-mode optional `PointeeStore` shape assertion is property-safe.
- `Tests/Test-Stage7D.ps1` creates the source reference PE and IR JSON, then invokes `-CompileIRJsonPath <json> -OutputExe <exe>` in a separate PowerShell child with no source argument; it executes the IR-only EXE, compares exact stdout and exit status with the source reference, and validates each IR PE with `Tools/SharnouPEVerify.ps1`.
- All five source-free JSON compile/run cases pass. All **20** malformed JSON mutations are rejected through `-CompileIRJsonPath` with a nonzero child exit, a diagnostic, and no emitted EXE. Stage 7D manifest: **34/34**.
- Raw serialized JSON audit on the two expanded fixtures: no `Actions` or `AstCondition` properties; every `CondBr` uses a typed Boolean virtual-register value. The nested fixture contains 3 Boolean Phi values and 3 direct `mark` call sites. The struct fixture contains 6 `Pair.y FieldAddr`, 8 `NullCheck`, and 4 `PointeeStore` instructions. No eager `LogicalAnd` / `LogicalOr` instructions remain in the logical fixture.
- Source-mode compiler path remains the existing reference/compatibility path. The dedicated JSON selector and linker are the new AST-free route; no change was made to the default branch or PRs #270–#277.

### Four exact-head Windows Server 2022 workflows — SUCCESS

All four jobs explicitly checked out and verified exact source/test HEAD `27c32768055daa383b9a023b44753d2fb91c97e9`:

| Event | Workflow | Run / job | Result |
|---|---|---|---|
| push | Stage 7A–7D | [51384000019](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51384000019) / 158760876786 | SUCCESS |
| pull_request | Stage 7A–7D | [51384029267](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51384029267) / 158760974755 | SUCCESS |
| push | cumulative M1–M6 / stack-unwind / Win64 ABI / Stage 7A–7D | [51383999952](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51383999952) / 158760878166 | SUCCESS |
| pull_request | cumulative M1–M6 / stack-unwind / Win64 ABI / Stage 7A–7D | [51384029084](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51384029084) / 158760975283 | SUCCESS |

Cumulative counts: M1–M6 **83/83**; stack probe/unwind **6/6**; RBX/nonvolatile runtime ABI **24/24**; Win64 typed ABI planner **61/61**; Stage 7A **23/23**; Stage 7B **39/39**; Stage 7C **70/70**; Stage 7D **34/34**; encoding **6/6**. Total: **340 functional/regression assertions plus 6 encoding checks**.

### Artifact and raw PE audit

- Direct Stage 7A–7D push artifact 17683589901: 295,202 B; ZIP SHA-256 `c667c6cd3fc4f822539b78dbd5c01dc02b1f17964b678c136d371a06d34f9257`.
- Direct Stage 7A–7D PR artifact 17684243505: 295,202 B; ZIP SHA-256 `eab9e4b02a9825290a593a6fe99037e2c6307ec0516a52044e5a6748c8ce3633`.
- Cumulative push Stage 7D artifact 17684398566: 295,202 B; ZIP SHA-256 `4e13a1af316a3ebd04a5a42a76c1660fb5432c23beb9ae725029f22a3e263ee2`.
- Cumulative PR Stage 7D artifact 17684112070: 295,202 B; ZIP SHA-256 `e68deed42e8c4ddd6b0a997aa979e2a608e786abae9acd2e2096941ef19a37dd`.
- All four archives have 37 member names; their payload contents are byte-identical (37/37). Each manifest reports 34/34; all five source PEs, five IR-only PEs and five JSON IR files have recomputed file length and SHA-256 bindings matching the manifest (15/15).
- Independently parsed all five raw IR-only PEs from the push and PR archives: each is AMD64 PE32+ with exactly `.text/.rdata/.idata/.reloc/.pdata/.xdata`; 9 import descriptors / 31 named imports; a DIR64 base relocation; valid exception-directory mapping; all .pdata function ranges map to .text and their Version 1 unwind records map to .xdata. Each PE also passed the repository verifier during the Windows run.
- IR-only PE sizes / runtime function rows: 9,216 B / 3; 8,704 B / 3; 8,192 B / 2; 6,144 B / 2; and 6,656 B / 2. All five IR PE payloads are byte-identical across all four archives.

### Scope boundary and disposition

**Technical qualification PASS for the requested five-fixture 7D-2A scope on the exact code/test head above; owner acceptance PENDING.** Keep PR #278 OPEN / DRAFT / UNMERGED.

This does not claim universal IR selector coverage for every standard-library builtin, arbitrary Win64 API call, string concatenation/substring or future opcode family. Those remain explicit follow-on work. The source-mode emitter remains the reference path; the JSON-only selector does not consume source AST/action objects. No successor milestone is generated before owner review of 7D-2A.


## Documentation-head qualification correction — 2026-12-23

The immediately preceding documentation-bearing head `86e95223331fb56f6b60be4017017ba5081af25d` was independently requalified after the 7D-2A code/test-head PASS. All four Windows Server 2022 workflows checked out and verified that exact SHA and completed SUCCESS:

- Stage 7A–7D push: run 51385247446 / job 158765225239.
- Stage 7A–7D pull_request: run 51385265513 / job 158765288200.
- Cumulative M1–M6 / stack-unwind / ABI / Stage 7A–7D push: run 51385247558 / job 158765224475.
- Cumulative M1–M6 / stack-unwind / ABI / Stage 7A–7D pull_request: run 51385265673 / job 158765288799.

The exact-head logs repeat Stage 7A 23/23, 7B 39/39, 7C 70/70 and 7D 34/34, and the cumulative suite confirms M1–M6 83/83, stack/unwind 6/6, RBX ABI 24/24 and ABI planner 61/61, plus source encoding 6/6. Final-head raw Stage 7D artifacts (direct and cumulative, push and PR) were downloaded; all 37 payloads match byte-for-byte across the four archives and the five raw IR-only PE files were independently parsed.

This correction is a documentation-only descendant and creates a new branch head that must receive its own exact-head four-workflow qualification before being called final. It does not change compiler, tests, fixtures or emitted binary semantics.

 
## Increment 7D-2A — canonical selector-input verifier hardening and exact-head requalification (2026-12-23)

Code/test head: b601c40af0a9d0b3c9a83fd71ad914621ecf03bf. PR #278 remains OPEN / DRAFT / UNMERGED.

### Independent audit finding and correction

- A post-implementation audit found a verifier/codegen input split: Verify-SharnouIR had validated the compatibility FunctionIR.Blocks view, while the IR-native emitter consumed FunctionIR.BasicBlocks. A crafted JSON mutation could alter BasicBlocks only and leave the verified Blocks view unchanged. This was a pre-codegen verification bypass and was treated as a blocker.
- In Stage0/SharnouCompiler.ps1, New-IRFunction now materializes both BasicBlocks and the compatibility Blocks view. The mandatory verifier requires both tables, verifies non-empty/count agreement and equivalent canonical JSON projections, then validates BasicBlocks — the exact stream passed to instruction selection.
- In Tests/Test-Stage7D.ps1, the shape audit and test traversal now select BasicBlocks. The semantic mutation harness synchronizes the compatibility view for the existing malformed cases, and adds a dedicated 21st mutation that alters only BasicBlocks. CompileIRJsonPath must reject this selector-view divergence with a diagnostic and no output EXE.
- This fix does not route source mode through the IR-native emitter and does not replace the source-mode instruction selector.

### Exact-head Windows Server 2022 qualification

All four required jobs checked out and logged the exact code/test SHA b601c40af0a9d0b3c9a83fd71ad914621ecf03bf; each run completed SUCCESS:

| Event | Workflow | Run / job | Result |
|---|---|---|---|
| push | Stage 7A–7D | [51391140298](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51391140298) / 158785785297 | SUCCESS |
| pull_request | Stage 7A–7D | [51391156991](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51391156991) / 158785842471 | SUCCESS |
| push | cumulative M1–M6 / stack-unwind / Win64 ABI / Stage 7A–7D | [51391140229](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51391140229) / 158785785120 | SUCCESS |
| pull_request | cumulative M1–M6 / stack-unwind / Win64 ABI / Stage 7A–7D | [51391156583](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51391156583) / 158785842142 | SUCCESS |

Cumulative results: M1–M6 83/83; stack-probe/unwind 6/6; RBX/nonvolatile Win64 runtime ABI 24/24; Win64 typed ABI planner 61/61; Stage 7A 23/23; Stage 7B 39/39; Stage 7C 70/70; Stage 7D 35/35; source encoding 6/6. Total: 341 functional/regression assertions plus 6 encoding checks. Each job explicitly logged the exact source commit.

Stage 7D is 35/35 in the Stage and cumulative push/PR lanes. The new BasicBlocks selector-view divergence mutation is logged as rejected before EXE emission. The five source-mode reference executions and five separate-process source-free JSON child-process compile/run executions pass exact stdout/exit comparisons; every emitted executable passes the strict PE verifier in CI. All 21 malformed JSON mutations are rejected through CompileIRJsonPath with nonzero status, a diagnostic and no EXE.

### Four-lane raw artifact and executable audit

All four Stage 7D artifacts were downloaded:

| Lane | Artifact ID | ZIP bytes | ZIP SHA-256 |
|---|---:|---:|---|
| Stage push | 17687581233 | 308,528 | 2ff1044adb3bf7a33363431924f3c4f1d422d528e9b2c29eff598e522497e703 |
| Stage pull_request | 17687307120 | 308,528 | 8593f57554cae8e19b4fe284cf52976c01e5a50eca2959de61cb5970a759643a |
| Cumulative push | 17687412348 | 308,528 | 9ac7418a6fc7281570895e6594526a922187247b41bf7d9128da2db1aecf3293 |
| Cumulative pull_request | 17688386637 | 308,528 | c9ad040a7329c3c61fd1821b3590f2843b3b280fe6a8a59f3363e88590c4bdbf |

Each archive contains 38 entries: five source-mode PEs, five IR-only PEs, five IR JSON dumps, 21 malformed JSON mutations, a valid injection and the manifest. All four archives have identical member names and 38/38 byte-identical payloads. Each manifest is 35 passed / 0 failed; the five source PE hashes, five IR PE hashes and five IR JSON hashes all recompute to their manifest bindings.

Independent raw parsing of all ten PEs confirmed AMD64 PE32+, exactly .text/.rdata/.idata/.reloc/.pdata/.xdata, nine import DLL descriptors / 31 named imports, the DIR64 relocation targeting the .rdata entry anchor at RVA 0x2000, populated exception-directory mapping, valid .pdata ranges into .text and Version 1 .xdata unwind references. The repository Windows PE verifier also passed for every source and IR-only image.

The five JSON files were independently inspected: no serialized Actions or AstCondition keys; every CondBr condition is a typed Boolean %vN register; no eager LogicalAnd / LogicalOr opcodes. The nested short-circuit fixture contains nine conditional edges and Boolean Phi joins. The five JSON-only executable payloads are byte-identical across all four lane archives:

- positive-01-ir.exe: 9,216 bytes; SHA-256 c42bbdd36e919c75ad225ef87e1d0cbb321a5630151a173623a2f3fbbf81488d.
- positive-02-ir.exe: 8,704 bytes; SHA-256 3adae49ec40d2f439464c16f381ee9721d2ca451b60bdf861acec41af73a2a96.
- positive-03-ir.exe: 8,192 bytes; SHA-256 595f4c8b26dbc24a147b96c37a3e1cdcde9ba651d1ab29d35741c6c55c7c0df3.
- positive-04-ir.exe: 6,144 bytes; SHA-256 fd3dbfe84ac9780e55c18ab0a1ab322ea31ce092a986e34ac1376522ca05dc04.
- positive-05-ir.exe: 6,656 bytes; SHA-256 d59301145fefc88d681d863de13f8e7a4a45423fd05f391887d234e43e5c854a.

Exact fixture outputs: nested/short-circuit/pointer calls 1\n33; struct/pointer-arrow 13\n22\n35\n13; slice 30\n2\n20; string IR-native; sret struct 17\n29.

### Disposition

Technical qualification PASS for the five-fixture 7D-2A scope on exact code/test head b601c40af0a9d0b3c9a83fd71ad914621ecf03bf; owner acceptance remains PENDING. The selector-view mismatch bypass is closed by verification of the actual canonical selector input and a negative compile-path mutation. This is not a claim of universal IR-native coverage for every builtin/intrinsic or arbitrary Win64 runtime call; explicitly unsupported or unexercised operations remain follow-on scope. Keep PR #278 OPEN / DRAFT / UNMERGED. No successor milestone, merge, promotion, release, default-branch change or PR #270–#277 modification is authorized.


## Increment 7D-2B — complete AST-free SharnouIR backend (2026-12-23)

- Owner authorization received for Issue #279. Execution branch: `milestone-7d-ir-complete-backend-20261223`; parent: 7D-2A exact HEAD `42f2ab788ef3e1cefeac71223a7636caccf68bd1`; current implementation/test/workflow HEAD at this documentation update: `e9a901662a0a57686741373f50ff59276c42d501`.
- Implemented initial source/IR convergence on `SharnouIR.v2 → Verify-SharnouIR → Emit-IRModuleFromInstructions`, typed `RuntimeBuiltin` instructions with exact Win64 import closure, AST-free string concat/substring/index and runtime builtin selectors, typed heap array allocation/index scaling, slice index/range validation, narrow primitive normalization, and new Stage 7D source/IR fixture and mutation coverage.
- `Emit-IRAction` and `Emit-IRFunction` definitions have been removed; AST Actions/AstCondition storage was removed from the canonical IR builder. Static source inspection is not runtime qualification.
- CI qualification and raw PE inspection are pending. Do not infer correctness or acceptance from this implementation description or from a green status label alone.
- Disposition: **IN PROGRESS / NOT ACCEPTED / OWNER REVIEW REQUIRED**. Keep the successor PR draft and unmerged until four exact-head Windows Server 2022 push/pull_request workflow runs, full regression results, raw PE artifact inspection, and owner review are complete.


## Increment 7D-2B — exact-head Windows qualification and independent PE audit (2026-12-23)

**Qualified code/test/workflow head:** `ab113d01cbb9ea8ed01e000eda4aadc4eddbb7dd` on `milestone-7d-ir-complete-backend-20261223`, directly descended from 7D-2A parent `42f2ab788ef3e1cefeac71223a7636caccf68bd1`. The four exact-head Windows Server 2022 lanes all completed SUCCESS and each logged the exact checkout SHA:

| Event | Workflow | Run / job | Result |
|---|---|---|---|
| push | Stage 7A–7D | 51439714674 / 158953591004 | SUCCESS |
| push | Cumulative M1–M6 / ABI / 7A–7D | 51439714650 / 158953590752 | SUCCESS |
| pull_request | Stage 7A–7D | 51439724171 / 158953622443 | SUCCESS |
| pull_request | Cumulative M1–M6 / ABI / 7A–7D | 51439724210 / 158953623120 | SUCCESS |

All lanes had zero failed steps. Exact logged suite totals in both cumulative lanes: M1–M6 83/83; stack probe/unwind 6/6; RBX/nonvolatile Win64 ABI 24/24; typed Win64 ABI planner 61/61; Stage 7A 23/23; Stage 7B 39/39; Stage 7C 70/70; Stage 7D 57/57; source-encoding self-tests 6/6. This is **363 functional/regression assertions plus 6 source-encoding checks (369 total)**. The Stage workflow logs independently report Stage 7A/7B/7C/7D as 23/23, 39/39, 70/70 and 57/57.

### Final-head artifact inventory

All artifact ZIPs below are from the exact code/test head `ab113d01cbb9ea8ed01e000eda4aadc4eddbb7dd`; the byte sizes and SHA-256 values below were recomputed locally and match the GitHub artifact digests.

| Evidence | Event | Artifact ID | ZIP bytes | ZIP SHA-256 |
|---|---|---:|---:|---|
| Stage 7D — direct Stage workflow | push | 17708935800 | 445,455 | `b0a4d4a606623ff518b27b507729daccaf42ff5dbeb732bc6d76997d51b14d34` |
| Stage 7D — direct Stage workflow | pull_request | 17708001525 | 445,455 | `e19a30f859ae9c375052b99b1e0fde3822c78ec86d5c54093dc3765469cf5316` |
| Stage 7D — cumulative workflow | push | 17708520849 | 445,455 | `6c0a594c6e2a133f79a5a54eef8978d595117f77fb98f12be449a95d4a2afd08` |
| Stage 7D — cumulative workflow | pull_request | 17708102632 | 445,455 | `be4b9efefca4a242752c11ba9d3f0b87b1d4e5cd4c7e9c8e5bda4945f0884cea` |
| Stage 7B | push | 17707991510 | 7,704 | `69ad0d7ccd63d907a4cd08acae3f88823c21f46844c27647a8c82f204879bed4` |
| Stage 7B | pull_request | 17708762633 | 7,704 | `78f203162ef81538034346e663d9a737d3c0640028a495d78aefa07ad9cf23bb` |
| Stage 7C | push | 17707157939 | 71,716 | `be245e9026ab9c97c202cf8bf779b8cb8b5037334ba719c3bdd8ea985c9439ac` |
| Stage 7C | pull_request | 17708218891 | 71,716 | `48de237a48887c9e149e5e45fb88812af0384ab72a41958831eef93737bd0fa8` |
| Win64 ABI | push | 17705989784 | 136,199 | `d456beea2e89dfbe5df36c0d14a97b282a8b9cd2c0ac954c16f5d090c1029e1d` |
| Win64 ABI | pull_request | 17709165510 | 136,199 | `868c6ddb1f126ab95537ca616f48ffd896e4577965b72bb711e47a6e033c110d` |

Push/PR member payload comparisons passed for every evidence pair: Stage 7D cumulative 66/66, Stage 7B 6/6, Stage 7C 70/70, Win64 ABI 2/2. The direct Stage 7D push/PR pair was also 66/66 byte-identical. Within each event, direct-vs-cumulative Stage 7D archives were 66/66 byte-identical.

### Independent raw PE examination

An independent bounds-checked raw parser inspected every executable in the requested final-head evidence archives: 71 PE files from the push set and 71 from the pull-request set (142 PE outputs). The two direct Stage 7D archives contributed 44 additional duplicate-payload PE parses; **186 PE parse operations passed**. Each image is AMD64 PE32+ (`0x8664` / `0x20B`) with exactly `.text`, `.rdata`, `.idata`, `.reloc`, `.pdata`, `.xdata` in that order. Import, IAT, relocation and exception data-directory ranges are file-backed and bounded; the 9 import descriptors resolve to 4 DLL names and 31 named APIs, with 40 IAT thunk slots. Every descriptor's IAT matches its ILT and terminates within the IAT directory. Relocation blocks are bounded and contain DIR64 type-10 relocations targeting file-backed `.rdata`. Every `.pdata` RUNTIME_FUNCTION range is sorted, non-overlapping and contained within file-backed `.text`; each referenced `.xdata` UNWIND_INFO is Version 1 with bounded unwind-code and optional handler/chain data.

The Stage 7D manifest is 57 passed / 0 failed / 57 total and binds 11 source-mode PEs, 11 separate-process IR-only PEs and 11 IR JSON files. All 11 corresponding source-mode and IR-only executables have matching byte size and SHA-256. The archive contains 31 malformed-IR mutation inputs; the Stage 7D run logs show the malformed CompileIR paths fail closed before executable emission.

### Disposition and documentation-head gate

Technical qualification is **PASS for the declared Increment 7D-2B coverage and the final code/test head above**. This is not owner acceptance. PR #280 must remain OPEN / DRAFT / UNMERGED; do not merge, promote or release. Default `Sharnou-Compiler` and PRs #270–#278 remain outside scope and unchanged.

This appended documentation creates a new documentation-bearing commit. The four exact-head Windows Server 2022 workflows must run again on that new HEAD; the results above do not qualify a later commit by inheritance. Keep Increment 7D-2B **IN PROGRESS / NOT ACCEPTED / OWNER REVIEW REQUIRED** until all four new-head runs and their artifact checks succeed and the owner explicitly accepts.


---

## Milestone 7E — Win64 ABI and PE32+ hardening candidate (2026-12-24)

**Disposition: DEFER / NOT ACCEPTED.** The scoped implementation and four exact-head Windows Server 2022 lanes pass, and raw PE evidence has been independently inspected. This is technical qualification evidence for the tested surface only; owner acceptance, merge, and promotion remain pending.

- Repository: `Sharnou/Sharnou-Compiler`.
- Base: verified Increment 7D-2B commit `3048071eb61636656ffd90848f8b2890431ba193`.
- Branch: `milestone-7e-abi-pe-hardening-20261223`. This named branch and Draft PR #281 already existed when this execution began; the branch was verified as a direct descendant of the exact base (4 commits ahead, 0 behind). The existing branch was continued rather than recreated or force-updated.
- Code/test head: `bfd803b87e9e6dee9d35af59c27f041a15bba0bc`. Draft PR [#281](https://github.com/Sharnou/Sharnou-Compiler/pull/281) targets `milestone-7d-ir-complete-backend-20261223` at the exact base SHA and remains OPEN / DRAFT / UNMERGED.
- Only the requested milestone branch/PR candidate was used. The default branch and PRs #270–#280 were not modified.

### Exact-head Windows Server 2022 CI

All four required lanes checked out and verified code/test HEAD `bfd803b87e9e6dee9d35af59c27f041a15bba0bc`, completed SUCCESS, and had no failed steps:

| Event / workflow | Run | Job |
|---|---:|---:|
| push — Stage 7A–7E | [51450247543](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51450247543) | 158989596860 |
| push — cumulative M1–M6 + Win64 ABI + Stage 7A–7E | [51450247641](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51450247641) | 158989597302 |
| pull_request — Stage 7A–7E | [51450257759](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51450257759) | 158989630736 |
| pull_request — cumulative M1–M6 + Win64 ABI + Stage 7A–7E | [51450257703](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51450257703) | 158989631005 |

The cumulative logs report: M1–M6 83/83 (Stage 2 25, Stage 4 20, PE verifier 4, Stage 5 25, Stage 6 9); stack-probe/unwind 6/6; RBX/nonvolatile runtime ABI 24/24; typed Win64 ABI planner 61/61; Stage 7A 23/23; Stage 7B 39/39; Stage 7C 70/70; Stage 7D 57/57; Stage 7E 16/16. Total: **379/379 functional/regression checks**, plus source-encoding 6/6. The encoding scan reported 121 tracked text/source files as UTF-8 without BOM and without NUL bytes.

### Stage 7E raw artifact audit

The four Stage 7E artifact archives were downloaded and independently inspected. Each is 150,749 bytes with 25 entries. Every named member payload is byte-identical across all four archives (25/25), including executables, malformed PE fixtures, IR JSON, and manifest.

| Lane | Artifact ID | ZIP SHA-256 |
|---|---:|---|
| push — Stage 7A–7E | 17710729022 | `50481250c0986c85be9a3ad151dabd11e59d92d6a8bad35437ffd88be772f7fd` |
| push — cumulative | 17712524595 | `04808246792e1b1d11520081ecfff0a30a074d1c919c691e9483c1466261c3b8` |
| pull_request — Stage 7A–7E | 17712401621 | `05e1b902197faf3d8a1bcdbb6bb91f46cf161bf6a8d2e7438c3acf7939d5ffa7` |
| pull_request — cumulative | 17711543035 | `23e90c15029502641ba3ba71fa0d601d1e5018f0a971cac747364c30ea890229` |

Independent raw parsing of all eight positive source-mode / IR-only executable entries found four byte-identical source/IR pairs:

| Fixture | PE bytes | SHA-256 |
|---|---:|---|
| positive-01 | 7,168 | `731e3ecfaf047c8cfaf4b33c592a2a282b3f415a1b68a2130d09f387a12c0136` |
| positive-02 | 8,192 | `68b1d76693d577b71a36d761787e51b801216bdb0b170275744cc3eaa7c39664` |
| positive-03 | 6,656 | `ca26f33da19e304006cead96616c4dcf77f414eb0277875197524a12c6b3d97a` |
| positive-04 | 29,696 | `87f328625110021a55c96bf200e990011b8ad3b1fadcb553a12d876f18469288` |

All eight positive PEs independently parsed as AMD64 PE32+ with a 240-byte optional header, the exact ordered six-section layout (.text/.rdata/.idata/.reloc/.pdata/.xdata), 0x1000 virtual and 0x200 raw alignment, SizeOfHeaders 0x400, accurate SizeOfImage, and DllCharacteristics 0x8140 (DYNAMIC_BASE | NX_COMPAT | TERMINAL_SERVER_AWARE). The .idata audit found nine import descriptors, 31 named imports, 18 distinct 8-byte-aligned ILT/IAT arrays, 2-byte-aligned Hint/Name records, consistent pre-bind IAT/ILT entries, and non-overlapping import subranges. The relocation directory contains the expected page-bounded DIR64 anchor relocation and ABS padding. The .pdata records were 1, 2, 4, and 2 respectively; each table was strictly BeginAddress-sorted, non-overlapping, and bounded by .text. Each associated .xdata record parsed as Version 1, with the generated RBP frame, UWOP_ALLOC_LARGE, UWOP_SET_FPREG, and UWOP_PUSH_NONVOL records consistent with the prologue and allocation size.

The four negative PE images are preserved in each archive and bind to the manifest's SHA-256 values. They deterministically exercise: missing TERMINAL_SERVER_AWARE (DllCharacteristics 0x0140), unsorted .pdata BeginAddress rows, an out-of-range .xdata UnwindData RVA, and an invalid base-relocation block size. The verifier's recorded diagnostics match the corresponding corruptions. The negative IR cases reject misaligned StackAlignment, invalid 24-byte ShadowSpaceBytes, malformed calling convention, and an unaligned frame descriptor before EXE emission; the source parser also rejects aggregate/array-by-value external imports with no EXE output.

### Implemented scope and retained boundaries

- `Emit-Win64CallIat` reserves the 32-byte shadow space plus stack arguments above it, rounds the outgoing call area to 16 bytes, emits caller cleanup, and checks the canonical import descriptor, Win64 convention, stack alignment, shadow space, IAT offset, and supported stack-argument descriptor kinds. The Stage 7E examples exercise 7-argument CreateFileA and 5-argument ReadFile/WriteFile calls.
- The nonvolatile stress fixture exercises RBX/RBP/RDI/RSI/R12–R15 across nested/imported calls. Other fixtures cover multi-function .pdata/.xdata and a deep frame (511 locals) using `__sharnou_chkstk`.
- `Tools/SharnouPEVerify.ps1` checks section/header layout, import and IAT/ILT/Hint-Name bounds and overlaps, relocation structure, sorted .pdata ranges, and Version 1 unwind operations including ALLOC_SMALL, ALLOC_LARGE, PUSH_NONVOL, SET_FPREG, SAVE_NONVOL, and SAVE_NONVOL_FAR.
- `Tests/Test-Stage7E.ps1` contains 16 checks and is included in `Test.ps1`; both Windows Server 2022 workflows include the Stage 7E suite on push and pull_request for this branch. The cumulative workflow retains the historical M1–M6, stack/unwind, runtime ABI, typed ABI planner, and Stage 7A–7D suites.
- The validated compiler surface remains the fixed/canonical runtime-import and compiler-owned builtin path exercised by these fixtures. This evidence does not assert a general user-declared arbitrary external FFI, nor OS-level `RtlLookupFunctionEntry`/`RtlVirtualUnwind` execution. The positive corpus currently emits large-allocation unwind records; the verifier's ALLOC_SMALL decoder is implemented but that opcode is not generated by the current >=4 KiB frame policy.

The documentation update that appends this record creates a documentation-only successor to the code/test head. Its exact-head Windows workflows must be checked independently; do not transfer the code/test-head run status to that newer commit. No ACCEPT, merge, promotion, default integration, or next-milestone qualification is authorized by this entry.


## Stage 8A — self-hosting lexer, parser and AST (2026-12-24)

- Branch: `stage8a-selfhost-frontend-20261224`; PR #283; code/test HEAD `398f8d5698c5d04b98b1b26c17f1e0bc2f5fdd8a`. This is a direct successor of the requested initial Stage 8A candidate `35312f1d6ce1da79889ca1cfb5957f4c0ecd0ba4`. PR #283 remains OPEN / DRAFT / UNMERGED. No default-branch changes and no changes to PRs #270–#281.
- The initial Stage 7A–8A push/PR and cumulative M1–M6 + Win64 ABI + Stage 7A–8A push/PR runs were inspected. Fixes were limited to: (1) remove the surplus final `}` in `Compiler/Stage8AFrontend.sharnou`; (2) correct `Set-IRFunctionLayout` in `Stage0/SharnouCompiler.ps1` so required temp slots equal the existing AST temporary budget plus IR spill definitions (bounded below by spill definitions + one), rather than taking the maximum of those independent regions. The previous max calculation overlapped the stack scratch buffer with an ABI argument slot, causing input bytes to be corrupted. (3) correct the negative-fixture writer to call static `[IO.File]::WriteAllText`; (4) preserve the exact negative-fixture source bytes instead of appending a newline, so the missing-terminator EOF diagnostic is line 1, column 14. Temporary byte diagnostics were removed before the qualified code head.

### Exact-head Windows Server 2022 CI — code/test HEAD

All four required workflows checked out exact HEAD `398f8d5698c5d04b98b1b26c17f1e0bc2f5fdd8a`, completed SUCCESS, and had no failed steps:

| Event / workflow | Run | Job | Conclusion |
|---|---:|---:|---|
| push — Stage 7A–8A | [51482875875](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51482875875) | 159099535616 | SUCCESS |
| push — cumulative M1–M6 + Win64 ABI + Stage 7A–8A | [51482875873](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51482875873) | 159099535930 | SUCCESS |
| pull_request — Stage 7A–8A | [51482882438](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51482882438) | 159099559410 | SUCCESS |
| pull_request — cumulative M1–M6 + Win64 ABI + Stage 7A–8A | [51482882370](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51482882370) | 159099559527 | SUCCESS |

The cumulative lanes report M1–M6 83/83; stack-probe/unwind 6/6; RBX/nonvolatile runtime ABI 24/24; typed Win64 ABI planner 61/61; Stage 7A 23/23; Stage 7B 39/39; Stage 7C 70/70; Stage 7D 57/57; Stage 7E 16/16; Stage 8A 37/37; and source encoding 6/6. Functional/regression total: **416 passed, 0 failed**; source-encoding checks are additional 6/6. Stage 8A separately reports 37/37 in both direct and cumulative logs.

### Stage 8A raw artifacts — four lanes

All four Stage 8A artifact archives were downloaded. Each ZIP is 574,251 bytes and contains 19 entries. ZIP digests differ because workflow archive member timestamps differ; independently extracted member-by-member SHA-256 comparisons established that all 19/19 payloads are byte-identical across the four lanes (including `Stage1Frontend.exe`, all Stage0 reference executables, frontend/IR JSON, all six negative fixtures, input and manifest).

| Lane | Run | Artifact ID | ZIP bytes | ZIP SHA-256 |
|---|---:|---:|---:|---|
| push — Stage 7A–8A | 51482875875 | 17726445712 | 574251 | `da7df74f98c7618cb8a82eb8858ef4d2911b4bdf679478c1868e79c9d12b42f8` |
| pull_request — Stage 7A–8A | 51482882438 | 17725223152 | 574251 | `ea0067018edf94bfb1d0631a77e74a1c4d3ee2a231677c1d5fe1998ca5bc3dd9` |
| push — cumulative | 51482875873 | 17725872110 | 574251 | `ad9e99108ad42065af532b0e0f54edb95db4cc0e92ef670e814e61f3e95a9274` |
| pull_request — cumulative | 51482882370 | 17727275108 | 574251 | `87825ca84d9a81ab3508ae52d18826274e673340c80466a44f0d0c90ea005950` |

### Independent Stage1Frontend.exe and manifest audit

The extracted `Stage1Frontend.exe` is 216,064 bytes, SHA-256 `EE02240C146BE137EFD6D080CC5399494A14ECDCD9981F6B7A82096590C95862`. An independent raw PE parser and GNU `objdump` inspection confirm AMD64 `Machine=0x8664`, PE32+ `Magic=0x20B`, exact `DllCharacteristics=0x8140`, and the exact ordered six-section layout `.text/.rdata/.idata/.reloc/.pdata/.xdata`. Section alignment is 0x1000 and file alignment 0x200. The import directory contains nine descriptors, 31 named imports across KERNEL32.dll, USER32.dll, D3D11.dll and DXGI.dll. The IAT directory is RVA 0x36070 / size 0x140; each IAT slot is 8-byte aligned. The 12-byte base-relocation directory contains the expected DIR64 relocation at RVA 0x35000 targeting `.rdata` plus ABS padding; no unexpected relocation types were found. The 36 `.pdata` runtime-function records are BeginAddress-sorted, non-overlapping and bounded by `.text`. All 36 referenced `.xdata` unwind records parse as Version 1 / no flags, RBP frame register with zero frame offset, and the generated ALLOC_LARGE / SET_FPREG / PUSH_NONVOL prologue codes with aligned allocation sizes.

The `Sharnou.Stage8A.Evidence.v1` manifest records `Result=PASS`, `Passed=37`, `Failed=0`, `Total=37`, three positive fixtures, and six negative fixtures. Direct log evidence confirms Stage0/Stage1 exact token kind and source-span differential, canonical AST shape/declaration/operator/precedence differential, source-span boundary checks and deterministic canonical dumps on all three positive fixtures. All six negative cases are rejected by Stage0 and by Stage1 with the expected source-located lexical or syntax diagnostic: invalid character, unterminated string, unterminated block comment, missing print close-paren, malformed typed parameter, and missing statement terminator. The manifest's Stage1Frontend hash matches the extracted executable.

### Disposition and documentation-head gate

Disposition: **technical qualification PASS for the tested Stage 8A scope; owner acceptance PENDING / DEFER — NOT ACCEPTED**. PR #283 remains OPEN / DRAFT / UNMERGED for owner review. This record creates a documentation-only successor HEAD; the four exact-head Windows Server 2022 workflows must be rerun on that documentation-bearing SHA and all must finish SUCCESS before that newer HEAD itself is described as qualified. No promotion, merge, default integration, or next-milestone authorization is implied.


## Stage 8B — self-hosted semantic checker and typed CFG IR (2026-12-24)

- Branch: `stage8b-selfhost-ir-verifier-20261224`; PR #284; exact code/test HEAD: `f83d01ecd6d4f5ec805de96cbdf0a933d4bd3ddc`; parent chain remains based on Stage 8A `d01df0d462b67da05fb61e63f966b6b3a89d3c1f`. PR #284 remains OPEN / DRAFT / UNMERGED and targets `stage8a-selfhost-frontend-20261224`. Default branch and PRs #270–#283 were not modified.
- Fixes recorded on this branch: replace the semantic helper's unsupported `String` ABI parameter with source-span byte comparisons; fix identifier/symbol equality to compare actual bytes from the original `Slice<Byte>` source buffer (the previous span-offset comparison failed to resolve equal names at different locations); initialize the fixture stem before artifact path construction under PowerShell StrictMode; and keep the `ReadOnlyData.OffsetPolicy` JSON string in one print fragment so no raw CR/LF enters a JSON string. `Test-Stage8BStrictJsonText` now rejects unescaped control characters inside JSON strings before parsing.
 
### Exact-head Windows Server 2022 workflows — code/test HEAD

All four required workflows checked out exact SHA `f83d01ecd6d4f5ec805de96cbdf0a933d4bd3ddc`, completed SUCCESS, and had no failed steps:

| Event / workflow | Run | Job | Conclusion |
|---|---:|---:|---|
| push — Stage 7A–8B | [51582126098](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51582126098) | 159426519956 | SUCCESS |
| push — cumulative M1–M6 + Win64 ABI + Stage 7A–8B | [51582126149](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51582126149) | 159426520425 | SUCCESS |
| pull_request — Stage 7A–8B | [51582133675](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51582133675) | 159426546912 | SUCCESS |
| pull_request — cumulative M1–M6 + Win64 ABI + Stage 7A–8B | [51582133702](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51582133702) | 159426547429 | SUCCESS |

The cumulative lanes logged M1–M6 83/83; stack/unwind 6/6; RBX/nonvolatile ABI 24/24; typed Win64 ABI planner 61/61; Stage 7A 23/23; Stage 7B 39/39; Stage 7C 70/70; Stage 7D 57/57; Stage 7E 16/16; Stage 8A 37/37; Stage 8B 25/25; and source encoding 6/6 additional. Functional/regression total: **441 passed, 0 failed**.

### Stage 8B artifact and raw PE audit

All four Stage 8B artifacts were downloaded and independently inspected:

| Lane | Run | Artifact ID | ZIP bytes | ZIP SHA-256 |
|---|---:|---:|---:|---|
| push — Stage 7A–8B | 51582126098 | 17767271883 | 132674 | `f7dd0062a531c4fa19caae21b3d8cb809fd11d8094aafe816d7cecea83321a18` |
| push — cumulative | 51582126149 | 17766937325 | 132674 | `b346d2c28f433e6563733058cf7660ab098da7ea90629fc3ebbd2dc3ecc87c4f` |
| pull_request — Stage 7A–8B | 51582133675 | 17767411588 | 132674 | `139a52f2957d72d263602ff183ffa24fba49f092fd585755ca02a8566a1c28a3` |
| pull_request — cumulative | 51582133702 | 17767802873 | 132674 | `8555b4ceaf2a085c925ec86bace42b221044f86b341bf8e833493ee168b42735` |

The four ZIPs contain 19 members each; independent SHA-256 comparison confirmed **19/19 payload files byte-identical** across all four archives. All three emitted `SharnouIR.v2` JSON files parse with a strict JSON parser after the control-character fix. The manifest `Sharnou.Stage8B.MiddleEnd.Evidence.v1` records PASS, 25 passed, 0 failed, three positive fixtures and 14 negative semantic fixtures.

Independent raw PE parsing covered all seven executable files in each archive (Stage1MiddleEnd.exe, three Stage0 source-reference executables, and three IR-compiled executables). All seven parse as AMD64 PE32+ (`Machine=0x8664`, `Magic=0x20B`) with the ordered six sections `.text/.rdata/.idata/.reloc/.pdata/.xdata`, 0x1000 section alignment, 0x200 file alignment, four imported DLLs / 31 named imports, a DIR64 relocation, and valid Version 1 unwind records. `Stage1MiddleEnd.exe` is 533,504 bytes, SHA-256 `0643e6e03f2d5e09094aebb0247515d9c96938a944715609f9f48f440c2a2167`, with 71 sorted `.pdata` function records and 71 valid `.xdata` unwind records. The three IR-compiled executables are 5,632 / 5,632 / 6,144 bytes; all three Stage0 reference executables are 5,632 / 5,632 / 6,144 bytes.

### Implemented scope and blocking limitations

- The semantic checker now resolves names by source-buffer text and includes checks for lexical scopes, struct field duplication/layout, primitive and aggregate types, function signatures, pointer borrow conflicts, local borrow escape, moved arrays, and source-located semantic rejection. The 14 negative cases exercise unresolved identifiers, non-Boolean conditions, incompatible declarations, function arity/type/return mismatches, borrow mutation/escape, move-after-use, duplicate struct fields, unknown struct field types, duplicate functions, null-to-scalar, and invalid `len`.
- **The IR builder is still deliberately narrow.** It currently lowers only top-level integer-literal `print` statements into a single `__entry` function with `entry -> epilogue`, `Const` / `Print` instructions, and `Br` / `Ret` terminators. Its three positive fixtures are `print(7);`, `print(42);`, and `print(7); print(8);`. It does **not** yet lower source functions, arithmetic, comparisons, if/else, loops, short-circuit logic, struct construction/field access, pointers, slices, bounds/null checks, or direct calls into executable CFG IR.
- `IrVerifier.sharnou` contains CFG, terminator, register-flow/dominance, type, pointer, field, call, and check-invariant helper routines. The current driver invokes a verifier contract self-test and synthetic two-block/register-flow data; it does **not** yet walk and verify the actual emitted module's complete CFG/instruction graph.
- `Compiler/IrBuilder.sharnou` remains a minimal AST dependency module; most current lowering/serialization logic remains in `Compiler/Stage8BMiddleEnd.sharnou`. The current evidence therefore does not qualify the requested complete self-hosting middle-end.

**Disposition: technical qualification PASS only for the explicitly tested narrow slice; overall Stage 8B = DEFER / NOT ACCEPTED.** Do not promote, merge, or integrate to default. Keep PR #284 OPEN / DRAFT / UNMERGED for owner review and further implementation. The documentation-only successor created by this entry requires its own four exact-head Windows Server 2022 workflow runs before that newer HEAD itself is described as CI-qualified.


### Documentation-bearing HEAD requalification correction — 2026-12-24

The documentation-bearing HEAD `595fa852a67dee1022a0b0fcb19a2c711a90fefa` has now passed all four exact-head Windows Server 2022 workflows. Each run checked out that exact SHA and completed SUCCESS:

| Event / workflow | Run | Job | Conclusion |
|---|---:|---:|---|
| push — Stage 7A–8B | [51585470097](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51585470097) | 159437651147 | SUCCESS |
| push — cumulative M1–M6 + Win64 ABI + Stage 7A–8B | [51585470139](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51585470139) | 159437651890 | SUCCESS |
| pull_request — Stage 7A–8B | [51585480027](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51585480027) | 159437682861 | SUCCESS |
| pull_request — cumulative M1–M6 + Win64 ABI + Stage 7A–8B | [51585480077](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51585480077) | 159437683988 | SUCCESS |

The four documentation-head Stage 8B artifacts (IDs 17766829880, 17768697910, 17768492274, 17767897785; each 132,674 bytes) were downloaded. Their ZIP SHA-256 values are respectively `301c68f13cd9b671c37c524cea646e63f8d8bee08ce77d2d50f92fe2ffc9a818`, `c34b28c36c4aece95b045314aa7233a47be1e0436a965cc054d79be46710c12a`, `fabb4ef1aba46527b8cceab9c6b4097cdf725637fe6e23c7379d34815d16dc4e`, and `d3dddd5862313e2cb6986b63c1c04935efa34caaa29c307fd5a4d4bdd43615c4`. All 19/19 member payloads are byte-identical across the four lanes and also byte-identical to the code/test-head payloads. Strict parsing passes for all three IR JSON files and the Stage 8B evidence manifest. Independent raw PE parsing again passes all seven executable files; Stage1MiddleEnd.exe retains SHA-256 `0643e6e03f2d5e09094aebb0247515d9c96938a944715609f9f48f440c2a2167` with 71 valid unwind records.

This closes the exact-head CI gate for documentation HEAD `595fa852a67dee1022a0b0fcb19a2c711a90fefa`; it does not change the Stage 8B scope limitation or disposition. Overall Stage 8B remains **DEFER / NOT ACCEPTED** pending full CFG/function/struct/pointer/slice/call lowering and actual-module verification. This correction itself creates a new documentation-only HEAD, which must receive its own four exact-head workflow runs before that newer SHA is called qualified.


### Stage 8B semantic-flow and IR-boundary continuation — 2026-12-24

- Branch: `stage8b-selfhost-ir-verifier-20261224`; PR #284; code/test HEAD `0db1c2e36e85fe5ce4697a7164d3b2b044e11a95`; base `d01df0d462b67da05fb61e63f966b6b3a89d3c1f`. This continues from the already documented Stage 8B branch; the branch was not reset and no unrelated PR/default-branch work was included.
- The `String` source-parameter ABI issue was already corrected in the inspected predecessor: semantic text is represented by the lexer-owned `Slice<Byte>` plus AST start/end offsets, and built-in identifier names use scalar discriminator codes rather than `String` parameters. A new harness probe declares `fn echo(value: String): String` and asserts it passes semantic analysis before the deliberately narrow lowerer returns `REJECT_LOWERING` code 95. This is an ABI/Sema boundary test, not proof that String-returning functions are lowered or executable.
- `Compiler/Sema.sharnou` adds ownership-state snapshots at conditional joins. A move that occurs in only one `if` arm is rejected at the conditional source location; a move of an outer owner in a `while` body is rejected because the loop may execute zero or multiple times. Two corresponding negative fixtures were added. These checks are conservative path-join rules; they do not by themselves qualify every borrow/lifetime rule in the language.
- Builder helpers were moved into `Compiler/IrBuilder.sharnou`; the middle-end driver now imports the frontend, Sema, builder, and verifier modules. Before JSON serialization, the currently supported literal-print builder calls `Stage8BVerifyLiteralPrintIR`, checking its two-block `entry -> epilogue` edge/terminators and each `Const` definition / `Print` use through CFG and register-flow checks. The generic CFG, type, pointer, field, call, null-check, and bounds-check helpers remain broader than the actually implemented source lowerer; the helper contract negative tests still include synthetic data.
- **Important remaining limitation:** the source-to-IR path is still limited to top-level integer-literal `print` statements. It does not yet lower multi-function programs, parameters/locals, arithmetic/comparisons, `if/else`, loops, short-circuit logic, structs/field accesses, pointers, slices, arrays, direct calls, or their actual-module CFG/type/check invariants. The new actual-module verifier path covers only the narrow literal-print shape. The requested complete Stage 8B feature set is therefore not implemented.
- The Stage 8B harness now includes three positive literal-print fixtures, 16 semantic negative fixtures (including branch/loop move-state cases), and the String-parameter semantic-boundary probe. The expected Stage 8B harness total is 28 assertions if all tests pass; no pass is inferred from the source or workflow declarations.
- Four Windows Server 2022 runs were created on code/test HEAD `0db1c2e36e85fe5ce4697a7164d3b2b044e11a95`: push cumulative run 51591933753, push Stage 7A–8B run 51591933748, pull_request cumulative run 51591945873, and pull_request Stage 7A–8B run 51591945915. At the time this entry was written, all four were still in progress; no SUCCESS or artifact audit is claimed for this HEAD. The documentation-bearing successor must also receive its own four exact-head runs.
- Disposition: **Stage 8B overall DEFER / NOT ACCEPTED**. PR #284 remains OPEN / DRAFT / UNMERGED. No promotion, merge, or default-branch integration is authorized.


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


## Stage 8B-2 exact code/test-head qualification — 2026-12-25

**Candidate branch:** `stage8b2-full-ir-lowering-20261224`  
**PR:** [#285](https://github.com/Sharnou/Sharnou-Compiler/pull/285), base `stage8b-selfhost-ir-verifier-20261224` at `2792dffb6d61e3fc992a83405a13bfde83b36ea0`.  
**Code/test HEAD:** `0b844197103972baced7961c77dca82c5ec33e02` (parent `572786797ef9dec5a86c9daa5264e83a9e0c8267`).  
**Disposition:** exact-head CI and independent PE/artifact audit PASS for the declared fixtures and tests; overall milestone remains **DEFER / NOT ACCEPTED** pending owner review. PR #285 remains OPEN / DRAFT / UNMERGED.

### Failure diagnosis and targeted correction

The first exact-head attempt at `572786797ef9dec5a86c9daa5264e83a9e0c8267` failed in `full-03-arrays-slices-strings.sharnou`. Stage1 emitted `REJECT_LOWERING` with AST node 28 and diagnostic 603 (outer code 251 + full-verifier code 352). The verifier's code-352 guard requires `SliceMake` to reuse the exact descriptor/range operand span from its preceding `BoundsCheck`. The original `SliceMake` lowering emitted the bounds check, then appended a second copy of the same three operands; the `SliceMake` therefore referenced a different operand span. The failure was not a malformed fixture or a PE/runtime problem.

Commit `0b844197103972baced7961c77dca82c5ec33e02` changes only `Compiler/IrBuilderFull.sharnou`: capture the operand cursor before the bounds-check emission and reuse the `BoundsCheck` operand span for `SliceMake`, removing the redundant second append. The verifier and schema registries were not changed. The exact raw Windows logs on the corrected HEAD show all three full fixtures lower and validate, and show the guard-mutation tests rejecting missing `NullCheck` / `BoundsCheck` as expected.

### Exact-head Windows Server 2022 runs — code/test HEAD

All four required runs below have `head_sha=0b844197103972baced7961c77dca82c5ec33e02`, concluded SUCCESS, and contain no failed job steps:

| Lane | Workflow run | Job | Result |
|---|---:|---:|---|
| Push — Stage 7A–8B | [51689157877](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51689157877) | `159783058307` (`windows-stage7a`) | SUCCESS |
| Push — cumulative M1–M6 + Win64 ABI + Stage 7A–8B | [51689157955](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51689157955) | `159783059237` (`windows-m6-83`) | SUCCESS |
| pull_request — Stage 7A–8B | [51689164969](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51689164969) | `159783079307` (`windows-stage7a`) | SUCCESS |
| pull_request — cumulative M1–M6 + Win64 ABI + Stage 7A–8B | [51689164974](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51689164974) | `159783079760` (`windows-m6-83`) | SUCCESS |

The cumulative PR raw log records 457/457 functional/regression checks, plus 6/6 source-encoding self-tests: M1–M6 83/83; stack-probe/unwind 6/6; RBX/nonvolatile Win64 runtime ABI 24/24; typed Win64 ABI planner 61/61; Stage 7A 23/23; Stage 7B 39/39; Stage 7C 70/70; Stage 7D 57/57; Stage 7E 16/16; Stage 8A 37/37; Stage 8B 41/41. The other three exact-head raw logs also report the Stage 8B suite as 41 passed / 0 failed / 41 total. Stage 7A–8B workflow logs print the combined Stage 7A + Stage 7B + Stage 7C + Stage 7D + Stage 7E + Stage 8A + Stage 8B result as PASS.

Stage 8B's 41 checks include three pre-existing positive IR cases, the three full fixtures, Stage0 ModuleIR validation, Stage0-to-IR executable stdout/exit parity, duplicate-SSA negative mutations, the missing-`NullCheck` and missing-`BoundsCheck` mutations, and 16 fail-closed semantic rejection cases with source locations. The full fixture reference/IR runtime outputs are:
- `full-01-control-flow-calls`: `7`, exit 0.
- `full-02-struct-pointer`: `4`, exit 0.
- `full-03-arrays-slices-strings`: `2|22|slice-ok`, exit 0.

The Stage8B evidence manifest in each artifact is `Sharnou.Stage8B.MiddleEnd.Evidence.v1`, `Result=PASS`, `Passed=41`, `Failed=0`, `Total=41`, target Windows Server 2022 / AMD64 / PE32+, schema `SharnouIR.v2`.

### Downloaded artifact integrity and push/PR payload comparison

All four `stage8b-selfhost-ir-verifier-0b844197...` artifacts (two push, two pull_request) were downloaded. GitHub artifact metadata and local archive SHA-256 agree; each ZIP is 389,227 bytes and contains 41 members:

| Lane | Artifact ID | Bytes | ZIP SHA-256 |
|---|---:|---:|---|
| Push Stage 7A–8B | [17811010934](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51689157877/artifacts/17811010934) | 389,227 | `1ce33d34628eaf1a8366d7dcf9e67045f46c6b67763cbda41559215d1022ff03` |
| Push cumulative | [17811081635](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51689157955/artifacts/17811081635) | 389,227 | `c767cb4982a03b62b724890240bec3b963ba65ed0ca4d34e8d4158da9c73b309` |
| pull_request Stage 7A–8B | [17811295433](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51689164969/artifacts/17811295433) | 389,227 | `b43f5989aa3dd3aec3a2a7bad93078c545e793aa6226719c68b83e9106d82a2a` |
| pull_request cumulative | [17810503611](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51689164974/artifacts/17810503611) | 389,227 | `6a2e5f41e920c1c801b2f7d1c6b87acf029a79193977bd247e449a94eb7a2dd9` |

The ZIP archives have different archive-level hashes (normal per-run ZIP metadata), but all four have exactly the same 41 member names and every member's uncompressed bytes match byte-for-byte across all four archives.

### Independent raw PE audit

An independent Python standard-library parser inspected all 13 executables in each downloaded archive. All 52 per-archive executable inspections passed with zero parse/audit errors. Every PE is AMD64 machine `0x8664`, PE32+ optional-header magic `0x20B`, with exactly the ordered six sections `.text/.rdata/.idata/.reloc/.pdata/.xdata`, `DllCharacteristics=0x8140`, section/file alignments `0x1000/0x200`, correctly located/aligned import directories, 8-byte-aligned ILT/IAT tables, DIR64 relocation entries, sorted non-overlapping `.pdata` function ranges, and bounded Version 1 `.xdata` unwind records with recognized unwind operations.

The 13 audited executables are one `Stage1MiddleEnd.exe`, three `Stage0-reference-0*.exe`, three full-fixture `*.stage0.exe` reference outputs, and all six Stage1-emitted IR-only `*.ir.exe` outputs (three positive and three full fixtures). Each has nine import descriptors, 31 named imports across `KERNEL32.dll`, `USER32.dll`, `D3D11.dll`, and `DXGI.dll`, and one DIR64 relocation. The Stage1 middle-end PE is 1,477,120 bytes with SHA-256 `c216574bb3211f8e10ca464caaa5a3ab1295ca00aa513ca140dc757c8acd25e5`; it has 177 strictly sorted/non-overlapping `.pdata` rows and 177 distinct bounded Version 1 `.xdata` records. The same Stage1 executable bytes are present in all four archives.

Executable SHA-256 inventory (identical in all four archives):

| Executable | Bytes | SHA-256 |
|---|---:|---|
| `Stage1MiddleEnd.exe` | 1,477,120 | `c216574bb3211f8e10ca464caaa5a3ab1295ca00aa513ca140dc757c8acd25e5` |
| `Stage0-reference-01.exe` | 5,632 | `b76d54ee07b21defdff2000e594ff8a3e413a5f3cb1df844328c903aa399d542` |
| `Stage0-reference-02.exe` | 5,632 | `b7238d7a520ec193b8350ff3c568f99179ee1cc52541c3653503044d381d9139` |
| `Stage0-reference-03.exe` | 6,144 | `8dd5ebcb50793b2661f914c0ac936cac905787f4e9306cd1a5f8a10eb5c1c3f6` |
| `full-01-control-flow-calls.stage0.exe` | 7,168 | `12bc9397c04a9e5d710606698e629ec1958a8d7b2aa931c97d37b091e4d8adc4` |
| `full-02-struct-pointer.stage0.exe` | 6,656 | `10e6539369498c50daf83474de433fc5a818c6317c9e47b47d4061fab6e617bc` |
| `full-03-arrays-slices-strings.stage0.exe` | 8,192 | `919684651bf93be70432249014ea9e0c9dc2f4c24ecfc5eb1519120db0f1f8cc` |
| `positive-01.ir.exe` | 5,632 | `65e4191278516fd30878fc594568e2f363769fe9a33c4a484144dd658e5b1f44` |
| `positive-02.ir.exe` | 5,632 | `49c081548c5e828b6622fa5173fa68bbdb8c0276eaac56e55040984d4b0591c4` |
| `positive-03.ir.exe` | 6,144 | `40afb8f8eb33335067ec72a4b87b642333fd12b16ce80af8d1d343699962420a` |
| `full-01-control-flow-calls.ir.exe` | 7,168 | `166dbd62103bda04e0473d6c7bd11f3a9b8bb069938b68cc9aeb5b202470ae52` |
| `full-02-struct-pointer.ir.exe` | 6,656 | `4c2f5a5673b1eee4354613c94527f84e1fc772723609a8907df9ab2c95db2592` |
| `full-03-arrays-slices-strings.ir.exe` | 8,192 | `88caed7bda26a510d11a7530be70036b9ef65188df3ba2e99e1ed342341e4e77` |

### Qualification boundary and next check

This records CI qualification for the declared Stage 8B-2 fixtures, semantic negatives, verifier mutations, generated IR and PE artifacts. It is not an owner acceptance, merge authorization, release approval, or general proof of every possible Sharnou source program. Keep Stage 8B-2 **DEFER / NOT ACCEPTED** until owner review resolves the remaining acceptance scope. The documentation-only commit created by this evidence append has its own new HEAD; rerun all four Windows Server 2022 lanes on that exact documentation-bearing HEAD before describing the branch's final tip as fully requalified. Do not modify the default branch or PRs #270–#284.


## Final branch-tip evidence review — documentation HEAD b590ef87 — 2026-12-25

A fresh verification pass reconfirmed the current candidate branch/PR state before this record: `stage8b2-full-ir-lowering-20261224` and PR [#285](https://github.com/Sharnou/Sharnou-Compiler/pull/285) both point at documentation HEAD `b590ef87df11cc6f1e8ea69758af1a54851adb01`; the PR base remains `stage8b-selfhost-ir-verifier-20261224` @ `2792dffb6d61e3fc992a83405a13bfde83b36ea0`. PR #285 is OPEN / DRAFT / UNMERGED.

### Four exact-head workflows rechecked

All four current run records have `head_sha=b590ef87df11cc6f1e8ea69758af1a54851adb01`, concluded SUCCESS, and have zero failed job steps:

| Lane | Run | Job | Result |
|---|---:|---:|---|
| Push — Stage 7A–8B | [51690955253](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51690955253) | `159788988052` | SUCCESS |
| Push — cumulative M1–M6 + Win64 ABI + Stage 7A–8B | [51690955234](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51690955234) | `159788988407` | SUCCESS |
| pull_request — cumulative M1–M6 + Win64 ABI + Stage 7A–8B | [51690962235](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51690962235) | `159789011798` | SUCCESS |
| pull_request — Stage 7A–8B | [51690962248](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51690962248) | `159789010557` | SUCCESS |

The cumulative push and PR raw logs both show M1–M6 83/83; stack-probe/unwind 6/6; RBX/nonvolatile Win64 runtime ABI 24/24; typed ABI planner 61/61; Stage 7A 23/23; Stage 7B 39/39; Stage 7C 70/70; Stage 7D 57/57; Stage 7E 16/16; Stage 8A 37/37; Stage 8B 41/41. Combined functional/regression total: **457/457**, plus source-encoding self-tests **6/6**. Both Stage 7A–8B lane logs report the combined Stage 7A–8B result PASS. All four raw logs independently print Stage 8B 41 passed / 0 failed / 41 total. No test, fixture, or negative verifier mutation failure remains on this HEAD.

### Fresh final-artifact download, digest and payload checks

The four final-head GitHub artifacts were downloaded again and their local ZIP SHA-256 values were recomputed. All are 389,227 bytes and have 41 members:

| Lane | Artifact ID | ZIP bytes | SHA-256 |
|---|---:|---:|---|
| Push Stage | [17811746347](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51690955253/artifacts/17811746347) | 389,227 | `dda2e04ffc6ab1dfef956ddf732439ecd6c86bcac49fbb6ce54ef9961d2db7b8` |
| Push cumulative | [17811745964](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51690955234/artifacts/17811745964) | 389,227 | `eac74eb1f383c93e364c95b879b50f13d5e19cd200e3d73ce0a369d05d0632c8` |
| PR Stage | [17811664009](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51690962248/artifacts/17811664009) | 389,227 | `babac4f184b42060d09c9be85d7bde38887c21c5523becf1eda8bc85236d6b89` |
| PR cumulative | [17811357655](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/51690962235/artifacts/17811357655) | 389,227 | `ac08b455026558d91f7ae35318702bc81e4180b15c43651905cb614a1710fa2d` |

GitHub artifact digests agree with these local hashes. ZIP-level digests differ, as expected, while all four have the same 41 member names and all 41 uncompressed member payloads are byte-identical.

### Manifest and independent PE validation rerun

The Stage 8B manifest in each archive independently parses as `Sharnou.Stage8B.MiddleEnd.Evidence.v1` with `Result=PASS`, `Passed=41`, `Failed=0`, `Total=41`, Windows Server 2022 / AMD64 / PE32+, and `SharnouIR.v2`.

The independent standard-library parser was rerun across the four freshly downloaded ZIPs: **13 PE files per archive, 52 PE inspections total, zero errors**. The 13 files are `Stage1MiddleEnd.exe`; the three `Stage0-reference-0*.exe`; the three full-fixture `*.stage0.exe`; and all six Stage1-emitted IR-only `*.ir.exe` files (three positive and three full fixtures). Each PE is AMD64 `0x8664` / PE32+ `0x20B`, exact ordered sections `.text/.rdata/.idata/.reloc/.pdata/.xdata`, `DllCharacteristics=0x8140`, `0x1000/0x200` section/file alignment, aligned import directory and 8-byte ILT/IAT tables, nine import descriptors / 31 named imports across KERNEL32.dll, USER32.dll, D3D11.dll and DXGI.dll, at least one DIR64 relocation, strictly sorted/non-overlapping `.pdata`, and bounded recognized Version 1 `.xdata` unwind data.

`Stage1MiddleEnd.exe`: 1,477,120 bytes, SHA-256 `c216574bb3211f8e10ca464caaa5a3ab1295ca00aa513ca140dc757c8acd25e5`, 177 sorted/non-overlapping `.pdata` rows and 177 distinct Version 1 `.xdata` records. All 13 executable payload SHA-256 values are identical across all four archives; their full inventory is listed in the immediately preceding Stage 8B-2 PE audit entry.

A second local machine check compared all uncompressed ZIP members across the four archives and revalidated every manifest plus the required PE headers, sections, imports, relocations and exception metadata. Result: **PASS**. The refreshed JSON report is `stage8b2_final_head_pe_audit_rechecked.json`; the parser is `audit_stage8b_pe.py`.

### Documentation-bearing successor check

This evidence append changes only the two requested documentation files and advances the candidate branch from `b590ef87df11cc6f1e8ea69758af1a54851adb01`. The resulting documentation-bearing successor HEAD must itself pass all four push/pull_request Windows Server 2022 workflows. Its exact SHA, four run IDs, conclusions, raw-log totals, and final artifact cross-check are recorded in the top-level final qualification comments on PR #285 and Issue #8. Keep PR #285 OPEN / DRAFT / UNMERGED and the disposition DEFER / NOT ACCEPTED pending owner review; do not modify the default branch or PRs #270–#284.


## Stage 8C-1 final exact-head qualification — recorded 2026-12-29

Candidate: stage8c1-selfhost-codegen-pe-20261225  
PR: #286, base stage8b2-full-ir-lowering-20261224 at 32de099354cf9211020b342433fd919d2593ec87  
Final pre-documentation code/test HEAD: b588331154c48b9f42c445e9954452786e962efa  
PR state at verification: OPEN / DRAFT / UNMERGED.

### Original failure evidence and root cause

The four user-specified initial workflows on 09632326dec487e693e787dde0efd1c2312a85e1 failed:

- Push Stage: run 52189001433; job 161384001736.
- Push cumulative: run 52189001476; job 161384001368.
- Pull-request Stage: run 52189006129; job 161384015691.
- Pull-request cumulative: run 52189006104; job 161384015813.

The original Stage 8C artifact ZIPs were downloaded again:
- Push artifact 18009422863, 420896 bytes, SHA-256 e0feb02d2806e80a00398ecb3562b9d9cd1416aec0735b1c737dab00c659a30a.
- PR artifact 18008786174, 420896 bytes, SHA-256 8bdd3173d1f83e1acecef90e2891cc492ab8a51c0bf195967e86b7913279282c.

The two original full-01-control-flow-calls.stage1-compile.stdout.txt payloads are byte-identical: 5130 bytes, SHA-256 217507d946846091f6000bae5681852afcdecfbca8da609ae8551b1850b38cd5. stderr.txt is empty (0 bytes; SHA-256 e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855). The diagnostic contains 92 DBG_CG_BEFORE_INSTRUCTION markers and 91 DBG_CG_AFTER_INSTRUCTION markers. It also contains the internal DBG_CG_AFTER_SLICE_VIEWS marker. Thus the compiler entered the 92nd Stage8CX64EmitInstruction call but did not emit its matching completion marker. The original diagnostic did not print the IR instruction index or opcode, so the log alone cannot truthfully identify a specific opcode. That boundary was then isolated against the actual code and exercised by the expanded end-to-end fixtures.

The confirmed ABI defect was high-arity forwarding of three independent fat Slice<Int64> parameters (regSlots, regOps, regTypes) through Stage8CX64EmitInstruction and its nested codegen helpers. Each Slice is a two-word descriptor. The 16-parameter emitter signature put all three register-context descriptors among numerous other fat arguments, forcing descriptor forwarding across the Win64 register/stack argument boundary. The correction consolidates the register state into one bounded registerContext: Slice<Int64>, backed by Int64[3072] and partitioned into [0..1024] register slots, [1024..2048] register operations, and [2048..3072] register types. The emitter and helper layers now pass one context descriptor rather than three independent descriptors. The test suite statically guards the bounded context and forbids the old three-Slice helper signatures.

The output-driven follow-up exposed and corrected related descriptor-value handling: Param emission now preserves both qwords of String/Slice/Array descriptors, and descriptor stores copy the pair rather than treating a data pointer as another descriptor address. The array-allocation path initializes the 64-bit descriptor length with a full-width store and retains the checked 1 MiB allocation bound. SliceMake derives element width from its typed result instead of generic metadata. The full-language regression fixture now forwards six Slice arguments through nested calls, exercising the fifth and sixth stack-passed arguments. Null-pointer retyping and nested pointer-dereference semantic/lowering paths were also hardened without weakening verifier rules.

Temporary DBG output and compiler-source print diagnostics were removed. Current source scans show no DBG_, TRACE_, or print( calls in Lexer.sharnou, Parser.sharnou, Sema.sharnou, IrBuilderFull.sharnou, IrVerifierFull.sharnou, CodeGenX64.sharnou, PeLinker.sharnou, or SharnouStage1.sharnou. Test-Stage8C.ps1 has unconditional source guards against print-based diagnostics and verifies that Stage1 emits exactly the sole success message on stdout with empty stderr.

### Four exact-head Windows Server 2022 workflow results

All four runs checked out the exact HEAD b588331154c48b9f42c445e9954452786e962efa and concluded SUCCESS with zero failed steps:

| Lane | Run | Job | Result |
|---|---:|---:|---|
| Push — Stage 7A–8C-1 | 52366593771 | 161971728287 | SUCCESS |
| Push — cumulative M1–M6 + ABI + Stage 7A–8C-1 | 52366593784 | 161974745509 | SUCCESS |
| Pull request — Stage 7A–8C-1 | 52366597802 | 161974773549 | SUCCESS |
| Pull request — cumulative M1–M6 + ABI + Stage 7A–8C-1 | 52366597795 | 161973066578 | SUCCESS |

The cumulative raw logs agree on M1–M6 83/83; stack-probe/unwind 6/6; RBX/nonvolatile Win64 ABI 24/24; typed Win64 ABI planner 61/61; Stage 7A 23/23; Stage 7B 39/39; Stage 7C 70/70; Stage 7D 57/57; Stage 7E 16/16; Stage 8A 37/37; Stage 8B 41/41; Stage 8C-1 21/21. Total: 478/478 functional/regression checks, plus source-encoding self-tests 6/6. The Stage-only workflow logs report the combined Stage 7A–8C-1 result PASS and Stage 8C-1 21 passed / 0 failed / 21 total. The cumulative logs report the same Stage 8C-1 result. Repository source-encoding scan: PASS.

### Final-head Stage 8C artifacts and ZIP integrity

All four final pre-documentation-head Stage 8C artifact ZIPs were downloaded locally. Each is 453958 bytes and contains 35 members. Local SHA-256 values match the GitHub artifact digest values:

| Lane | Artifact ID | ZIP bytes | SHA-256 |
|---|---:|---:|---|
| Push — Stage | 18082411504 | 453958 | d980384a3579be26fb4abfbab697a8ec173e0a1b683fed4d60e7f675ee4ecb44 |
| Push — cumulative | 18080584125 | 453958 | 21e927c4515a593043b02cd30c4039928dada511faddfab6baf77baee13edc94 |
| PR — Stage | 18081466991 | 453958 | 9ce1cef30ff71217a0f51039f90d7398c656a4cc4dc924c24080a03489abb3b6 |
| PR — cumulative | 18079803632 | 453958 | 82e061dda669ce263450f2e189353248800004ec29d51d362457c6ae71b07bc0 |

The ZIP-level hashes differ, but all four archives have identical 35-member name sets and all 35 uncompressed payloads are byte-identical across push Stage, push cumulative, PR Stage, and PR cumulative. All executable payloads are also byte-identical across all four.

The Stage 8C-1 manifest in each archive is Sharnou.Stage8C1.SelfHostingCodeGenPE.Evidence.v1, Result PASS, Passed 21, Failed 0, Total 21, target Windows Server 2022 / AMD64 / PE32+. Stage1Compiler.exe is 2016768 bytes; SHA-256 8bdbeccbc9637e9edfac99a041e08609c9cf68afbbe1625df67e9862c521bede. The manifest Stage1Compiler hash matches the independently computed file hash in every archive.

Each of the three positive Stage1 compile logs contains exactly 35 bytes on stdout: Stage1: PE32+ executable written. followed by CRLF. Each stderr is empty (0 bytes). The three Stage1-generated positive executables reproduce the Stage0 reference runtime stdout and exit code exactly:
- full-01-control-flow-calls: exit 0; stdout lines 7, 15, -1, -128, 0, -1, -128, 1, 1, -4, 4, 255, 65535, 4294967295, 1, 6148914688373205675.
- full-02-struct-pointer: exit 0; stdout 4, 4, 42.
- full-03-arrays-slices-strings: exit 0; stdout 12, 2, 22, 66, 115, slice-ok. The first value 12 is the six-argument nested Slice-forwarding case (six descriptors of length two).

The four compiler-negative fixtures fail closed with the expected lexical/syntax/semantic/borrow exit classifications (15, 16, 17, 17) and no output executable. Seven native runtime guard executables cover null dereference, null assignment, nested pointer dereference, null call argument, positive out-of-range indexing, negative indexing, and array-size overflow; each exits with the expected classified code 21 after PE verification.

### Independent PE audit

An independent standard-library PE parser audited every .exe in each of the four downloaded ZIPs: 14 executables per archive, 56 archive/executable inspections total, zero parser errors. The 14 files comprise Stage1Compiler.exe, three Stage0 reference PEs, three Stage1-compiled positive-fixture PEs, and seven Stage1-compiled runtime-guard PEs.

Every inspected executable passed all required checks: AMD64 Machine 0x8664; PE32+ OptionalHeader.Magic 0x20B; exact ordered section layout .text/.rdata/.idata/.reloc/.pdata/.xdata; DllCharacteristics 0x8140; SectionAlignment 0x1000; FileAlignment 0x200; mapped/aligned import directory and 8-byte-aligned ILT/IAT; nine import descriptors and 31 named imports across KERNEL32.dll, USER32.dll, D3D11.dll, and DXGI.dll; DIR64 relocation entries; sorted non-overlapping .pdata runtime-function ranges; and bounded, recognized Version 1 .xdata unwind records. All 14 images passed these structural checks in all four archives.

Executable inventory (the same bytes and hashes occur in all four archives):

| Executable | Bytes | SHA-256 | .pdata/.xdata |
|---|---:|---|---:|
| Stage1Compiler.exe | 2016768 | 8bdbeccbc9637e9edfac99a041e08609c9cf68afbbe1625df67e9862c521bede | 230 / 230 |
| full-01-control-flow-calls.stage0.exe | 14848 | 260dd0e96d2829d403d52a73b01c8dc71fb40b6a83e80e6049a0014f0a3b2c6f | 4 / 4 |
| full-01-control-flow-calls.stage1.exe | 12800 | 70d11f77a5e707495dc54e0abb8e6cbe42b0d50feaf45f13b4520e7f3eed56ac | 4 / 4 |
| full-02-struct-pointer.stage0.exe | 8192 | 411b48b70b1ffeda8d3fdeeb379d7ced29e240460f88e9828279228728e5fc1f | 3 / 3 |
| full-02-struct-pointer.stage1.exe | 7680 | a18614c21b48a218023c3b9dedf3ca107aa50fc21dfd0b17acf8bc1ae3919630 | 3 / 3 |
| full-03-arrays-slices-strings.stage0.exe | 12288 | 07607c1dd40fbf4093cace6891fdc230165a811c5d55ffc40f27ac13a5003405 | 4 / 4 |
| full-03-arrays-slices-strings.stage1.exe | 11264 | dd756f927eccce459c6844e55c2cf8de7d58353ac9dd2477a6464ccf45f17924 | 4 / 4 |
| runtime-array-size-overflow.exe | 6144 | 7f3492ae818ed69305b65cebf90aa5c81dc345bb8f4634f5151fb932745e5226 | 1 / 1 |
| runtime-bounds-check.exe | 6144 | 9a6f02b6d21a2a68b06212ee079df2392805fa5b5693237908eb1a9d55ab1d98 | 1 / 1 |
| runtime-negative-bounds-check.exe | 6144 | 07526b19c594b914f60cc2cd5a6c42f21210dfeb780849800056a23376ba4e85 | 1 / 1 |
| runtime-nested-pointer-dereference-check.exe | 5632 | 468b235cc08419be947117860a10c2ad70aac8e6e05b6099f2a48e0e368b7a17 | 1 / 1 |
| runtime-null-assignment-check.exe | 6144 | 4bf57399f5e6d00a6770de6a3fcc20a3ffac3dbe7cbca29f14f7057126a17815 | 1 / 1 |
| runtime-null-call-argument-check.exe | 6144 | 1fa7f60fc118499d492bfa20fe2165d98208fa08066d1a7916e4ba9d8fefe259 | 2 / 2 |
| runtime-null-check.exe | 5632 | 7cb9a2648c00c7b1b15b33f61fc60f09ebea1065399b65826db0130c0e2b3987 | 1 / 1 |

### Disposition and next candidate

Technical qualification for Stage 8C-1 is PASS on the above exact code/test head and all four workflows. This is not owner acceptance, merge authorization, release approval, or default-branch promotion. Keep PR #286 OPEN / DRAFT / UNMERGED and disposition DEFER / NOT ACCEPTED pending owner review. The default Sharnou-Compiler branch and PRs #270–#285 remain untouched.

Proposed next candidate after owner review: Stage 8C-2 — deterministic self-hosted compiler bootstrap. It should prove Stage1Compiler.exe can compile the compiler source set into a Stage2Compiler.exe, then Stage2Compiler.exe can repeat the bootstrap; compare Stage1/Stage2/Stage3 compiler hashes and behavior; re-run the complete Stage 8C fixtures and negative/guard cases through the bootstrapped compiler; and independently audit every resulting PE/import/relocation/unwind structure. This is a proposal only: no new branch, scope selection, or implementation is authorized by this record.

## Stage 8C-1 exact-head artifact re-audit — 2026-12-29 — source/evidence HEAD 54bd6ed2

This entry records the exact documentation-bearing candidate HEAD that corrected the previously transcribed executable SHA-256 in the Stage 8C-1 inventory. Branch `stage8c1-selfhost-codegen-pe-20261225`, PR #286, exact checked-out HEAD `54bd6ed2bb197eee9f48d66dcf092826fbabea1c`; base `stage8b2-full-ir-lowering-20261224` @ `32de099354cf9211020b342433fd919d2593ec87`. The PR remains OPEN / DRAFT / UNMERGED.

### Original failing artifact re-inspection

The original push artifact 18009422863 and PR artifact 18008786174 were downloaded again. Both contain the same 5,130-byte `full-01-control-flow-calls.stage1-compile.stdout.txt`, SHA-256 `217507d946846091f6000bae5681852afcdecfbca8da609ae8551b1850b38cd5`; both stderr files are empty (SHA-256 is the empty-file digest `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855`). The stdout has 92 `DBG_CG_BEFORE_INSTRUCTION` markers and 91 `DBG_CG_AFTER_INSTRUCTION` markers. It proves that the 92nd emitter invocation was entered without a matching completion marker; the debug format omitted instruction index/opcode, so the original text artifact cannot identify a unique opcode. Source inspection identified the Win64 high-arity descriptor-forwarding hazard: three separately passed `Slice<Int64>` register-context slices were forwarded through the instruction emitter and nested helpers. The fix consolidates those into a bounded 3,072-element `Int64[]` / one `Slice<Int64>` context partitioned into three 1,024-element ranges. Subsequent actual fixture output exposed the descriptor-value bug as well: a `Param` result for String/Slice/Array preserved only its data pointer. The backend now preserves both descriptor qwords on Param and descriptor stores, keeps structs on their separate by-reference path, stores array descriptor length as a full 64-bit value with an overflow bound, and derives SliceMake element width from its result type.

### Four exact-head Windows Server 2022 workflow lanes

All four runs checked out and verified exact HEAD `54bd6ed2bb197eee9f48d66dcf092826fbabea1c`, completed SUCCESS, and have zero failed steps:

| Lane | Run | Job | Result |
|---|---:|---:|---|
| Push — Stage 7A–8C-1 | [52396688932](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/52396688932) | 162076438676 | SUCCESS |
| Push — cumulative M1–M6 + ABI + Stage 7A–8C-1 | [52396688960](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/52396688960) | 162076138171 | SUCCESS |
| Pull request — Stage 7A–8C-1 | [52396695037](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/52396695037) | 162076486733 | SUCCESS |
| Pull request — cumulative M1–M6 + ABI + Stage 7A–8C-1 | [52396695070](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/52396695070) | 162075931711 | SUCCESS |

Both cumulative raw logs report M1–M6 83/83; stack-probe/unwind 6/6; RBX/nonvolatile Win64 runtime ABI 24/24; typed Win64 ABI planner 61/61; Stage 7A 23/23; 7B 39/39; 7C 70/70; 7D 57/57; 7E 16/16; 8A 37/37; 8B 41/41; and 8C-1 21/21. Total **478/478 functional/regression checks**, plus source-encoding self-tests **6/6**. Both Stage-only logs report the combined Stage 7A–8C-1 result PASS. Every job has zero failed steps.

### Four final-head Stage 8C-1 artifact ZIPs

The final-head push and PR Stage and cumulative ZIPs were downloaded. All four are 453,958 bytes and contain 35 members. Their locally recomputed SHA-256 values match the GitHub artifact digests:

| Lane | Artifact ID | ZIP bytes | SHA-256 |
|---|---:|---:|---|
| Push — Stage | 18093244013 | 453958 | `752b2fefd91db6627df3449a6643188d132755b397d8b73c78737ee6491bb6d5` |
| Push — cumulative | 18090999817 | 453958 | `054300d8a61832423fc6548917cd95f7b505af1040e90c19c43714de553ed883` |
| PR — Stage | 18094212283 | 453958 | `8333432520feb98a55050fddac7c2cb01210b1dad1d6e992c0c5e0a35e5f821c` |
| PR — cumulative | 18093838772 | 453958 | `0949d372a2108e2584a759ab13cb5922d19f9f5904254e04107d7861f8a28c43` |

The four ZIP-level hashes differ, but all 35 member names and all 35 uncompressed member payloads are byte-identical across all four archives. The manifest in each archive is `Sharnou.Stage8C1.SelfHostingCodeGenPE.Evidence.v1`, `Result=PASS`, 21 passed / 0 failed / 21 total. `Stage1Compiler.exe` is 2,016,768 bytes, SHA-256 `8bdbeccbc9637e9edfac99a041e08609c9cf68afbbe1625df67e9862c521bede`; the manifest hash matches in all four.

Each of the three positive Stage1 compile logs is exactly 35 bytes on stdout (`Stage1: PE32+ executable written.\r\n`, SHA-256 `859b4d1251b936ea2d3bbf3a11b99b54b3f555a17d8eb8c06a97a21516bf1ec8`) and zero bytes on stderr. The three Stage1 executable outputs match Stage0 runtime output/exit status, including the six-argument nested Slice-forwarding case in `full-03-arrays-slices-strings` (first output value 12). Four compiler-negative fixtures reject fail-closed without producing output executables. Seven runtime guard executables terminate with classified exit code 21.

### Independent PE parser results

An independent standard-library parser inspected all 14 executable members in each archive: **56/56 PE inspections, zero errors**. The 14 images are `Stage1Compiler.exe`, three Stage0 reference executables, three Stage1 positive-fixture executables, and seven Stage1 runtime-guard executables. Every image satisfies AMD64 Machine `0x8664`, PE32+ Magic `0x20B`, exact ordered six sections `.text/.rdata/.idata/.reloc/.pdata/.xdata`, `DllCharacteristics=0x8140`, section/file alignment `0x1000/0x200`, correctly mapped/aligned import directory and 8-byte-aligned ILT/IAT, nine import descriptors and 31 named imports across KERNEL32.dll, USER32.dll, D3D11.dll and DXGI.dll, DIR64 relocation, sorted non-overlapping `.pdata` ranges, and bounded recognized Version 1 `.xdata` unwind records. Every PE manifest hash matches its corresponding actual executable. The Stage1 compiler has 230 sorted `.pdata` entries and 230 distinct Version 1 unwind records. The complete 14-executable size/SHA-256 inventory is in the preceding Stage 8C-1 qualification section; the correction in this HEAD repairs the `full-02-struct-pointer.stage1.exe` digest to `a18614c21b48a218023c3b9dedf3ca107aa50fc21dfd0b17acf8bc1ae3919630`.

### Disposition and post-documentation gate

Technical qualification PASS is established for the audited Stage 8C-1 product on exact HEAD `54bd6ed2bb197eee9f48d66dcf092826fbabea1c`. This remains separate from owner acceptance, merge authorization, release approval, and default-branch promotion. Disposition remains **DEFER / NOT ACCEPTED pending owner review**; PR #286 remains OPEN / DRAFT / UNMERGED, and default branch plus PRs #270–#285 remain untouched.

This documentation append creates a new candidate HEAD. It must receive all four exact-head Windows Server 2022 workflow runs and its own final Stage 8C artifact/PE audit before that successor HEAD is called fully requalified. The exact successor SHA, run IDs, artifact digests and post-append audit result will be recorded in the PR #286 and Issue #8 qualification comments. Proposed successor, strictly after owner review: Stage 8C-2 deterministic self-hosted compiler bootstrap (Stage1 → Stage2 → Stage3 reproducibility, identical behavior and complete positive/negative/runtime regression, plus independent PE/import/relocation/unwind audit). Proposal only; no successor branch or implementation is authorized here.


## Stage 8C-2 — full self-hosting bootstrap fixed-point candidate — 2026-12-29

**Owner authorization:** granted in the 2026-12-29 session for Stage 8C-2, defined as Stage0 → Stage1 → Stage2 → Stage3 with bit-for-bit equality between Stage2Compiler.exe and Stage3Compiler.exe.

**Repository identity and scope**
- Repository: `Sharnou/Sharnou-Compiler`.
- Requested base: `stage8c1-selfhost-codegen-pe-20261225` at exact SHA `b8c6b2a77fc280ea14ba7ccac4e2cb2421022a17`.
- At preflight, branch `stage8c2-selfhost-bootstrap-20261229` and Draft PR #287 already existed in the repository. They were preserved and continued rather than deleted/recreated. PR #287 targets the requested Stage 8C-1 branch and reports the exact base SHA above.
- Candidate code/test HEAD after the current repair: `01652df04d414197e117526d23408df0f837d0c2`. PR #287 is OPEN / DRAFT / UNMERGED.
- The required Stage 8C-1 preflight runs for exact base HEAD `b8c6b2a77fc280ea14ba7ccac4e2cb2421022a17` all completed SUCCESS: push Stage 7A run 52412984724; push M1–M6 baseline run 52412984575; pull_request Stage 7A run 52412985456; pull_request M1–M6 baseline run 52412985353. The 4/4 confirmation was posted on PR #286 and Issue #8 (Issue #8 comment 8172049215); no commit was added to the Stage 8C-1 branch.
- No changes were made to the default branch or PRs #270–#286.

**Source closure and static capacity review**
- `Tests/Test-Stage8C2.ps1` resolves the import closure from `Compiler/SharnouStage1.sharnou` by deterministic dependency-first DFS, strips the resolved import directives and checks the exact ten-module closure: Ast, Token, Lexer, Parser, Sema, IrBuilderFull, IrVerifierFull, CodeGenX64, PeLinker and SharnouStage1.
- Static measurement of those ten source modules at the base yielded 402,094 source characters (approximately 0.383 MiB) and 229 declared `fn` definitions. The candidate IR function ceiling is 256; this is a static source count, not evidence that the module has compiled successfully.
- The Stage1 driver accepts up to 4 MiB source, sizes token and AST buffers from the input/token counts, allocates a 1,087,808-element Int64 IR workspace, 16 MiB code storage, 4 MiB data storage, 8,197 labels, 512 function-offset Int64 entries, 1,024 runtime-function Int64 entries and 131,072 fixup Int64 entries. The IR workspace partitions were statically checked against the allocated workspace bounds. Actual utilization and successful full-tree compilation remain subject to Windows execution evidence.
- The PE writers in Stage0 and the native `PeLinker.sharnou` explicitly write COFF `TimeDateStamp = 0`. This source-level fact is not, by itself, a fixed-point result.

**Initial failure and targeted repair**
- The first observed Stage 8C-2 candidate HEAD was `88cb7210930c2fbc3f5bc4be526c728eb0a664af`. Its Windows logs exposed native exit `0xC00000FD` (stack overflow) while the full-source Stage1 compile was between parser completion and semantic-analysis completion. The temporary trace path used to localize this boundary also violated the existing Stage 8C-1 source-hygiene rule against TRACE diagnostics in compiler source.
- The candidate repair at `01652df04d414197e117526d23408df0f837d0c2` raises stack reserve/commit in both Stage0-generated and self-hosted PE headers to 64 MiB / 64 KiB. Heap reserve/commit remain 1 MiB / 4 KiB. `Tests/Test-Stage8C2.ps1` checks and records the stack reserve/commit fields for generated executables. Temporary `--trace`/TRACE compiler-driver code and its failed-run diagnostic block were removed so the Stage 8C-1 hygiene invariant can pass.
- The fix is a hypothesis supported by the stack-overflow boundary and PE header change; it is not yet verified by a successful complete Stage1 self-compilation.

**Exact-head Windows Server 2022 CI — pending at this record**
All four requested workflows have been triggered for code/test HEAD `01652df04d414197e117526d23408df0f837d0c2`. The last observed states were:
| Lane | Run | State |
|---|---:|---|
| Push — Stage 7A–8C-1 | 52435753267 | pending |
| Push — cumulative M1–M6 + ABI + Stage 7A–8C-1 | 52435753286 | in progress |
| Pull request — Stage 7A–8C-1 | 52435756014 | in progress |
| Pull request — cumulative M1–M6 + ABI + Stage 7A–8C-1 | 52435756013 | pending |

At the last poll, no failure step was reported, but no run had completed. The active push cumulative job was 162206302221 at the large-frame stack-probe/unwind test; the active PR Stage job was 162206308016 at the combined Stage 7A–8C-1 suite. These are not Stage 8C-2 PASS results. The Stage 8C-2 test, Stage2/Stage3 fixed-point hash, positive/negative parity and output executables have not yet been confirmed from completed run logs.

**Evidence and disposition**
- `Tests/Test-Stage8C2.ps1` is wired into `Test.ps1` and both Windows workflows. The branch is included in both push and pull_request filters; both workflow lanes invoke Stage 8C-2 and upload `Build/Stage8C2Evidence/`.
- The Stage 8C-2 test is intended to build Stage1 via Stage0; compile the deterministic full-source bundle with Stage1 to Stage2; compile the same bundle with Stage2 to Stage3; require SHA-256(Stage2) == SHA-256(Stage3); PE-verify the native outputs and zero timestamps; and test positive/runtime-negative parity plus fail-closed compiler negatives.
- No final-head Stage 8C-2 workflow has yet completed SUCCESS in the evidence available at this record. The Stage1Compiler.exe / Stage2Compiler.exe / Stage3Compiler.exe artifact set has not been downloaded or independently audited. Do not claim fixed-point, bit-identical output, runtime parity, artifact qualification or a technical PASS.
- **Disposition: DEFER / NOT ACCEPTED.** PR #287 remains OPEN / DRAFT / UNMERGED for owner review. The exact-head CI and executable-artifact audit must be completed before any technical qualification decision. Owner acceptance, merge, default-branch promotion and release remain separate decisions.


## Stage 8C-2 — native IR-lowering failure, partial artifact audit and diagnostic follow-up — 2026-12-29

This entry supersedes the earlier pending-only snapshot above. It records observed evidence from the first end-to-end Stage8C2 execution attempt; it does not qualify the bootstrap.

**Exact code/test candidate state**
- Branch: `stage8c2-selfhost-bootstrap-20261229`; Draft PR #287; base: `stage8c1-selfhost-codegen-pe-20261225` at `b8c6b2a77fc280ea14ba7ccac4e2cb2421022a17`.
- After the first source/capacity implementation, Windows exposed stack overflow `0xC00000FD` in Stage1 compilation. Stage0 and native PE writers were changed to request 64 MiB stack reserve / 64 KiB stack commit. This moved the failure boundary: Stage0 subsequently emitted Stage1Compiler.exe, which was accepted by the PE verifier, and Stage1 completed parsing/semantic analysis of the full bundle but returned an IR-lowering rejection.
- A second source-level failure was found in the inherited Stage8C1 test guard added by this PR: it expected an older x64 encoding for the 4 MiB `read_file` bound, whereas the actual current emitter compared the stack-local length at `[rsp+0x40]` against 4,194,304. The code's 4 MiB bound was unchanged. `Tests/Test-Stage8C.ps1` was corrected to assert the actual `81 7C 24 40 imm32` form rather than weaken the limit. This correction is on branch commit `de616f71498866f8372d7023928522a1c4dbbbff`.
- Candidate driver diagnostics were then added on failure only. At `d57a70cc56355576925804d898c90dbcf3dad36e`, the Stage1 IR-lowering rejection exit is encoded as `100000000 + errorCode * 1000000 + (errorNode + 1)`. This is intended to reveal the IR-builder error-code / AST-node pair from the next Windows process exit, including error paths that leave the error code zero. Successful compile output and the normal frontend/semantic failure exit classifications are unchanged.
- **Current branch HEAD before this documentation commit:** `d57a70cc56355576925804d898c90dbcf3dad36e`. This documentation update will create a successor HEAD and that successor must be re-run on Windows Server 2022 before it is considered exact-head qualified.

**Observed execution and artifact from the previous code/test HEAD**
- Push/PR M6 run `52435756013`, job `162207849303`, checked out `01652df04d414197e117526d23408df0f837d0c2`. The Stage8C2 step ran and failed at Stage1 → Stage2: native exit 18, stdout `Stage1: IR lowering rejected the input.`, empty stderr. Stage2Compiler.exe was not emitted, so Stage3 and fixed-point comparison were not reached.
- Artifact ID `18109891587`, archive SHA-256 `c62e83e5d9655d690cc58be057d7ba8ea702e42adc4fb8789120af6bd1fa5908`, size 481,900 bytes. It contained Stage1Compiler.exe (2,017,792 bytes), deterministic source bundle (403,371 bytes), logs and failure manifest; no Stage2Compiler.exe or Stage3Compiler.exe.
- Bundle evidence: ten exact modules were resolved in dependency-first order; two bundle builds matched at SHA-256 `2686FFD9BBEBBC68640E08B604D0E06A6C5BEFF3B1E4577E1E5BC3B8D0283EF7`.
- Stage1Compiler.exe SHA-256 `52fbbac8e00bc3b18d1a9277878f8b9d4e7ea0fd08f5c796b4341358b254cfda`. Stage0 log and embedded PE verifier reported PASS.
- An independent binary inspection of the downloaded Stage1Compiler.exe confirmed: MZ/PE signature; PE header offset 128; Machine `0x8664`; PE32+ `0x20B`; zero COFF timestamp; six sections in the expected order (`.text/.rdata/.idata/.reloc/.pdata/.xdata`); 0x1000 section / 0x200 file alignment; 64 MiB stack reserve / 64 KiB commit; nine import descriptors, four unique DLLs, 31 named imports; 230 sorted runtime-function entries and 230 distinct Version-1 unwind records. This is an independent audit of Stage1 only, from a pre-final-head run. It is not an audit of the required Stage2/Stage3 pair.
- The Stage8C1 static source guard failed in the same earlier code/test head due to the stale test regex described above. This was not a PE or runtime regression. The guard was updated as described; requalification is pending.

**Exact-head CI and remaining qualification gates**
- The next candidate code/test HEAD with the richer error diagnostic is `d57a70cc56355576925804d898c90dbcf3dad36e`. The Actions API had not yet returned its four exact-head run records when this entry was prepared. Do not substitute earlier-head workflow results.
- Four required lanes remain mandatory on the final documentation-bearing HEAD: push Stage 7A–8C1; push cumulative M1–M6 + Win64 ABI + Stage 7A–8C1; pull_request Stage 7A–8C1; pull_request cumulative M1–M6 + Win64 ABI + Stage 7A–8C1. All must conclude SUCCESS with no failed qualification steps.
- The Stage1 → Stage2 IR-lowering rejection is the current blocking technical defect. Use the encoded exit value to recover `errorCode` and `errorNode`, locate the exact lowering failure in `IrBuilderFull.sharnou`, fix the root cause (not merely the diagnostic), then rerun exact-head CI.
- Required but not yet observed: Stage1 → Stage2 success; Stage2 → Stage3 success on byte-identical bundle; SHA-256(Stage2Compiler.exe) == SHA-256(Stage3Compiler.exe); zero COFF timestamps; positive, runtime-negative, lexical, syntax, semantic and ownership/borrow fixture parity; final manifest evidence; and independent PE/audit of Stage1, Stage2 and Stage3 from the final exact-head artifacts across the four workflow lanes.
- **Disposition: DEFER / NOT ACCEPTED.** PR #287 remains OPEN / DRAFT / UNMERGED. No fixed-point, full CI PASS, final artifact audit, technical acceptance, merge or default-branch promotion is claimed. Default branch and PRs #270–#286 remain untouched.


## Stage 8C-2 evidence-manifest hardening — 2026-12-29

A final review of the failed pre-fix manifest found two evidence-quality issues, fixed before treating any later artifact as authoritative:

1. The original Boolean expression treated two empty Stage2/Stage3 hash strings as equal. In a partial failure manifest, this could misleadingly set `FixedPointSHA256Equal=true` even though neither output executable existed. The predicate now requires both SHA-256 strings to be non-empty before equality is true.
2. The `Executables` array was populated only after Stage3 and the fixed-point comparison. If Stage1 or Stage2 existed but a later step failed, the manifest omitted already-produced binaries. The test now appends each executable's verified size, SHA-256, machine, optional-header magic, COFF timestamp and stack reserve/commit immediately after its PE verification. Partial manifests therefore retain the binaries that were actually produced, without implying that missing stages exist.

These evidence-only corrections are on code/test head `5b6a54c007ebd15f4d6641ae274dab0ca9073ee3`. The prior IR-lowering failure remains the open compiler blocker; no change to the IR lowering logic or fixed-point result is claimed. This entry's documentation commit will create another successor SHA and therefore requires the four exact-head workflows to be checked at that final head.


## Stage 8C-2 native x64 string-pool bound repair — 2026-12-30

**Branch:** `stage8c2-selfhost-bootstrap-20261229`; PR #287 OPEN / DRAFT / UNMERGED. **Starting code/test HEAD:** `f80dbcad9b5632cdf1ff87474fbaf82793465871`. **Source-fix HEAD before this documentation update:** `7ed81fc233d20c5fb97022d7955497b0e646b445`.

### Reproduced native emitter defect

The Windows Server 2022 push cumulative workflow `52775625115`, job `163351315367`, failed Stage1 → Stage2 with native exit 20 (not a timeout). Its raw log reported:

- IR basic block 3790; source byte offset 23363; first instruction in that block.
- Opcode 1 (Const), result register 29, result type 2 (String), zero operands, metaA 128, metaB 1.
- Stage1's failure was in `Stage8CX64EmitInstruction`'s String Const path, which rejected `metaA >= 128`.

The producer contract is explicit in `Compiler/IrBuilderFull.sharnou`: the string pool accepts indices 0–511 (`poolIndex < 512`) and stores entries in `workspace[3248448..3250496]`. The backend's 128-entry guard was stale. The observed index 128 was therefore valid under the existing IR-builder contract; changing verifier rules or enlarging buffers was not appropriate.

### Minimal source repair and diagnostic cleanup

- Commit `b807a77400a98bc01adfd264f2ea77afe35f0c08`: in `Compiler/CodeGenX64.sharnou`, changed the String Const metadata bound from 128 to 512 to match the producer. Restored the emitter's ordinary `100 + blockIndex` failure classification instead of temporary block/instruction-index encoding.
- Commit `7ed81fc233d20c5fb97022d7955497b0e646b445`: removed the temporary Stage1 codegen diagnostic print block from `Compiler/SharnouStage1.sharnou`, retaining the stable failure message and standard codegen failure exit 20. The separate IR-lowering path retains its documented exit 18 classification.
- Static source scan of `CodeGenX64.sharnou`, `SharnouStage1.sharnou`, `PeLinker.sharnou`, `IrBuilderFull.sharnou`, and `IrVerifierFull.sharnou` found no remaining temporary codegen diagnostic labels, `DBG_` or `TRACE_` instrumentation. This is source inspection, not executable-output evidence.
- No IR verifier, IR schema, PE linker validation, import contract, relocation contract, or PE acceptance rule was weakened.

### Exact-source-head CI state at documentation preparation

The four exact-head workflows were triggered for `7ed81fc233d20c5fb97022d7955497b0e646b445`:

| Event | Workflow | Run | Job | Last observed state |
|---|---|---:|---:|---|
| Push | Stage 7A | 52783656666 | 163378873560 | IN PROGRESS; combined Stage 7A–8C-1 step failed; independent Stage 8B evidence step running |
| Push | M1–M6 baseline | 52783656771 | 163378822360 | IN PROGRESS; Stage 8C-1 qualification running |
| Pull request | M1–M6 baseline | 52783669315 | 163378912362 | IN PROGRESS; Stage 8C-1 qualification running |
| Pull request | Stage 7A | 52783669279 | 163381800767 | IN PROGRESS; combined Stage 7A–8C-1 step failed; independent Stage 7D evidence step running |

The failed combined-step logs were not yet available because those jobs had not finished. These two failures must be diagnosed from their completed raw logs; they cannot be silently treated as Stage 8C-2 passes. The remaining cumulative runs were still executing. The final Stage 8C-2 test result on this source head was therefore **not yet established**.

The previously downloaded failing `f80dbc` PR artifact was ID `18251473583` (504,512 ZIP bytes; SHA-256 `f5610e2eba662be950bd5cea7d122e17b690aacb4683d4053d5871fce9d9ab15`). It contained Stage1Compiler.exe only; no Stage2/Stage3 fixed point existed at that head. Its manifest correctly recorded empty Stage2/Stage3 hashes and `FixedPointSHA256Equal=false`.

### Disposition and required next gate

**DEFER / NOT ACCEPTED.** No Stage2 or Stage3 executable has yet been qualified, no Stage2/Stage3 SHA equality has been observed, and no final-head three-executable PE/member-parity audit has been completed. Do not declare the Stage 8C-2 root cause fully qualified from the static emitter correction alone. Read the completed exact-head failure logs, repair any independent Stage 7A workflow failures, and run all four Windows lanes successfully. Then audit all three executables and update the documentation-bearing successor head; that successor must itself receive four exact-head Windows results. PR #287 remains OPEN / DRAFT / UNMERGED; default branch and PRs #270–#286 remain untouched.


## Stage 8C-2 exact fixed-point evidence; PowerShell fixture-evidence collector repair — 2026-12-30

**Branch:** `stage8c2-selfhost-bootstrap-20261229`; PR #287 remains OPEN / DRAFT / UNMERGED. **Preceding documentation-bearing HEAD:** `f523d38084082feb2fbb58184e81cc48079a8d5e`. **Harness repair commit:** `7c5e906806e421fef4ed5566a9546dd07e27d7a0`.

### Stage 8C-2 bootstrap fixed point actually reached

Final-doc-head push cumulative run `52788173276`, job `163397215443`, ran Stage 8C-2. Its Stage 0 → Stage 1 → Stage 2 → Stage 3 sequence reached a real fixed point:

- Stage0 emitted Stage1Compiler.exe and the Windows PE verifier accepted it.
- Stage1Compiler.exe compiled the identical ten-module source bundle into Stage2Compiler.exe, with no PowerShell compile step.
- Stage2Compiler.exe compiled the identical source bundle into Stage3Compiler.exe, with no PowerShell compile step.
- Stage2Compiler.exe and Stage3Compiler.exe were confirmed byte-identical: both 1,453,568 bytes, SHA-256 `EDD6F0CA832CE828A371DC857359C2C03649AFF05809105EB27B89654A6E1E8C`.
- Compiler child-process stdout was exactly the canonical `Stage1: PE32+ executable written.` line and stderr was empty for the successful Stage1→2 and Stage2→3 compiler invocations.

The evidence artifact from this run is ID `18258302374`, ZIP size 1,237,263 bytes, SHA-256 `fae1ed23d01f090839d67c8c427936dbe06866a2f2fb42e3502bb0eb0b80a21f`. Manifest `Sharnou.Stage8C2.SelfHostingBootstrap.Evidence.v1` reports the three executable hashes and fixed-point equality above, but overall Result=FAIL (5 passed / 1 failed) because the test harness raised after fixed-point creation.

### Exact test-harness defect isolated and repaired

The raw Windows log localized the failure to `Tests/Test-Stage8C2.ps1:395`:

```text
Exception calling "Add" with "1" argument(s): "Collection was of a fixed size."
At Tests/Test-Stage8C2.ps1:395
$script:Positive.Add(...)
```

Root cause: PowerShell variable names are case-insensitive. The script declared script-scope evidence collectors `$script:Positive` and `$script:Negative`, then later assigned fixture arrays to `$positive` and `$negative` in the same script scope. Those assignments replaced the intended generic-list collector variables with fixed-size arrays. The compiler and generated PE files were not the cause of this failure; the manifest's FAIL status is accurate because parity/negative fixture accounting stopped at this harness exception.

Repair commit `7c5e906806e421fef4ed5566a9546dd07e27d7a0` changes the evidence collector names to `$script:PositiveEvidence` and `$script:NegativeEvidence` at declaration, manifest serialization and append sites. The positive/negative fixture arrays retain their local names. This is a test-harness scope repair; no compiler, verifier, linker or PE acceptance rule was changed.

### Independent PE inspection of the three binaries in the failed-harness artifact

The downloaded ZIP was independently parsed outside the Windows test harness. Stage2 and Stage3 were additionally compared byte-for-byte (not only by matching hashes).

| PE property | Stage1Compiler.exe | Stage2Compiler.exe | Stage3Compiler.exe |
|---|---:|---:|---:|
| Size | 2,112,000 | 1,453,568 | 1,453,568 |
| SHA-256 | `9C5658A001D6C560744F8FCE714804E5905781B346C6AD92417188B4B0CC16F4` | `EDD6F0CA832CE828A371DC857359C2C03649AFF05809105EB27B89654A6E1E8C` | same as Stage2 |
| Machine / OptionalHeader.Magic | AMD64 `0x8664` / PE32+ `0x20B` | same | same |
| COFF TimeDateStamp | 0 | 0 | 0 |
| DllCharacteristics | `0x8140` | `0x8140` | `0x8140` |
| Ordered sections | `.text .rdata .idata .reloc .pdata .xdata` | same | same |
| Section / file alignment | `0x1000 / 0x200` | same | same |
| Import descriptors / named imports | 9 / 31 | 9 / 31 | 9 / 31 |
| Misaligned named import RVAs / IAT thunks | 0 / 0 | 0 / 0 | 0 / 0 |
| Relocations | one DIR64 entry | one DIR64 entry | one DIR64 entry |
| .pdata | 256 records, sorted and non-overlapping | same | same |
| .xdata | 256 Version 1 records; all 4-byte aligned | same | same |

The parser confirmed the requested AMD64/PE32+ identity, exact six-section order, zero timestamp, DllCharacteristics, import alignment, DIR64 relocation, sorted/non-overlapping runtime-function table and Version 1 unwind records for all three binaries. This independent PE result validates those binaries from this run only; it does not complete the remaining Stage 8C-2 positive, runtime-negative and invalid-input parity gates.

The first positive bootstrap fixture (`bootstrap-01-control-flow-calls`) reached the evidence append at line 395, after its Stage0/Stage1/Stage3 compile, PE verification, runtime parity comparisons and clean Stage0 exit check had executed. The script then stopped at the collector collision. The manifest has no negative-fixture results because the negative and runtime-negative phases were not reached.

### Disposition and final-head requalification requirement

**DEFER / NOT ACCEPTED.** The compiler's Stage0→Stage1→Stage2→Stage3 fixed point is now evidenced, with Stage2/Stage3 bit identity and independent PE inspections. The overall workflow is not a success: run `52788173276` concluded FAILURE only because the harness collector threw; the Stage 8C-2 manifest records 5/6 checks. The collector repair is committed at `7c5e906806e421fef4ed5566a9546dd07e27d7a0`, but has not yet been qualified by exact-head Windows execution. The source-head runs from `7ed81fc` and the prior docs-head runs are historical only.

Next: update this state and the issue register, then require four exact-head Windows Server 2022 push/PR workflows to finish on the final documentation-bearing HEAD. The repaired harness must complete all positive fixtures, runtime-negative parity, negative lexical/syntax/semantic/ownership cases and zero-timestamp assertions. Download and audit both final push and PR Stage8C2 artifact ZIPs, reconcile every uncompressed member, and independently re-inspect the final-head Stage1/Stage2/Stage3 binaries. Only then may a final exact-head qualification summary be posted. PR #287 remains OPEN / DRAFT / UNMERGED; default branch and PRs #270–#286 remain untouched.

## Stage 8C-2 exact-head bootstrap qualification — Windows Server 2022 — 2026-12-30

**Technical disposition: QUALIFICATION PASS; DEFER / NOT ACCEPTED pending owner review.** This entry supersedes the prior Stage 8C-2 pending and failed-harness snapshots. The exact tested code/test HEAD is `556389d4d692b9eb46cbedccb6367ffe9a7611e8`; the documentation commit that appends this entry creates a successor HEAD and must itself receive four new exact-head Windows Server 2022 workflow successes and a successor artifact audit.

### Exact tested source and four required workflow results

- Repository: `Sharnou/Sharnou-Compiler`.
- Branch: `stage8c2-selfhost-bootstrap-20261229`; PR #287; base `stage8c1-selfhost-codegen-pe-20261225`.
- Exact source SHA checked out by every run: `556389d4d692b9eb46cbedccb6367ffe9a7611e8`.
- Final code/test repair immediately preceding this qualification: commit `556389d4d692b9eb46cbedccb6367ffe9a7611e8`, which corrected the Stage 8C runtime-guard test expectations to match the observed Stage0-compatible exit status 1. The native guard remains fail-closed; compiler/verifier/PE acceptance criteria were not weakened.

| Event | Workflow lane | Run ID | Job ID | Conclusion | Failed steps |
|---|---|---:|---:|---|---:|
| Push | Cumulative M1–M6 + ABI + Stage 7A–8C-2 | 52821446375 | 163507942356 | SUCCESS | 0 |
| Push | Stage 7A–8C-2 | 52821446398 | 163507942677 | SUCCESS | 0 |
| Pull request | Cumulative M1–M6 + ABI + Stage 7A–8C-2 | 52821456362 | 163507975453 | SUCCESS | 0 |
| Pull request | Stage 7A–8C-2 | 52821456008 | 163507973574 | SUCCESS | 0 |

All four runs are completed, were checked out at the exact same source SHA `556389d4d692b9eb46cbedccb6367ffe9a7611e8`, and have successful jobs with zero failed steps. The raw job logs independently show the Stage 8C-2 fixed-point message, all four positive parity fixtures, runtime-negative parity, and the completed 15/15 manifest. The final PR Stage 7A–8C-2 run completed SUCCESS at 2026-12-30T20:00:53Z.

### Stage 8C-2 manifest and end-to-end fixed point

The final artifact manifest is `Sharnou.Stage8C2.SelfHostingBootstrap.Evidence.v1`:

- `Result=PASS`, `Passed=15`, `Failed=0`, `Total=15`.
- Deterministic dependency-first bundle: 10 compiler modules, 427,153 bytes, SHA-256 `1D21252105365F4DBDDA14A978598C7512A54D21E80534D9820CEDF51310AD56`.
- Stage0 emitted Stage1Compiler.exe; Stage1 compiled the same complete bundle into Stage2Compiler.exe; Stage2 compiled the identical bundle into Stage3Compiler.exe. No PowerShell compile step is used for Stage1→Stage2 or Stage2→Stage3.
- Stage1Compiler.exe: 2,112,000 bytes; SHA-256 `A98313C6375E176E941F45943436FF6A0761A9ADAE74D5F117DAF36089176361`.
- Stage2Compiler.exe and Stage3Compiler.exe: 1,453,568 bytes each; both SHA-256 `1653226EF7D8FF48C4C859B56EE2760EB786FE6C1BA9AC230FDAC87E540018C7`. Raw executable byte arrays were independently compared and are bit-for-bit identical; `FixedPointSHA256Equal=true`.
- Stage1→Stage2 and Stage2→Stage3 stdout each contain exactly the 35-byte canonical line `Stage1: PE32+ executable written.\r\n`; both stderr files are zero bytes. The stdout SHA-256 is `859b4d1251b936ea2d3bbf3a11b99b54b3f555a17d8eb8c06a97a21516bf1ec8`; the empty stderr SHA-256 is `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855`.

The 15 passing assertions cover deterministic source bundling; Stage0→Stage1, Stage1→Stage2 and Stage2→Stage3 compilation; byte-identical Stage2/Stage3; four positive Stage0/Stage1/Stage3 runtime-parity fixtures; runtime-negative stdout/exit parity; four fail-closed lexical, syntax, semantic and ownership/borrow rejection cases; and zero COFF timestamps on Stage2/Stage3.

Positive fixture outputs match across Stage0, Stage1 and Stage3:
- `bootstrap-01-control-flow-calls`: `7\r\n42\r\n`.
- `bootstrap-02-struct-pointer`: `4\r\n4\r\n`.
- `bootstrap-03-arrays-slices-strings`: `2\r\n22\r\nbootstrap-fixed-point\r\n`.
- `bootstrap-04-logical-return-values`: `1\r\n0\r\n1\r\n0\r\n`.
The runtime-null guard has matching Stage0/Stage1/Stage3 stdout and exit status. Stage0 rejects each invalid compiler input; Stage1 and Stage3 have exact matching fail-closed rejection output and classified exits (lexical 15, syntax 16, semantic 17, ownership 17).

### Final-head Stage8C2 artifact inventory and payload comparison

All four Stage8C2 artifact ZIPs were downloaded from the four successful exact-head runs. Each archive is 1,275,086 bytes and contains 107 members.

| Workflow run | Artifact ID | ZIP bytes | Locally recomputed ZIP SHA-256 |
|---:|---:|---:|---|
| 52821446375 — push cumulative | 18272252288 | 1,275,086 | `334102bce1eab35b3110f61db323fb628e2c51487680d9f5d67b99d8557253a5` |
| 52821446398 — push Stage | 18272152181 | 1,275,086 | `db2f2debd77157c6d00c4f36656eae376bc1ccb350fc8f3c34be6a41059f7fb4` |
| 52821456362 — PR cumulative | 18272008118 | 1,275,086 | `2a1edea5651b778d4e2e52e369b47e984f430cb3b0097252a7db13a5da27b5ff` |
| 52821456008 — PR Stage | 18273830438 | 1,275,086 | `816bec34ddea8a4ce065f56ed9244ce67fde6ca097fd319b11f63c6372f7bec6` |

The ZIP-level hashes differ, but all four archives have identical member-name sets and every one of the 107 uncompressed member payloads is byte-identical across all four archives. Executable, manifest, test output and compiler stdout/stderr payloads therefore agree across both workflow types and both events.

### Independent PE32+ audit of all three final-head executables

The three executable byte streams from the final-head Stage8C2 artifact were independently parsed outside the Windows harness. The same members were verified identical in all four archives.

| PE property | Stage1Compiler.exe | Stage2Compiler.exe | Stage3Compiler.exe |
|---|---|---|---|
| Size | 2,112,000 | 1,453,568 | 1,453,568 |
| SHA-256 | `A98313C6375E176E941F45943436FF6A0761A9ADAE74D5F117DAF36089176361` | `1653226EF7D8FF48C4C859B56EE2760EB786FE6C1BA9AC230FDAC87E540018C7` | same as Stage2 |
| Machine / Magic | AMD64 `0x8664` / PE32+ `0x20B` | PASS | PASS |
| COFF TimeDateStamp | 0 | 0 | 0 |
| DllCharacteristics | `0x8140` | `0x8140` | `0x8140` |
| Ordered sections | `.text/.rdata/.idata/.reloc/.pdata/.xdata` | same | same |
| Section / file alignment | `0x1000 / 0x200` | same | same |
| Imports | 9 descriptors / 31 named imports / 4 DLLs | same | same |
| Import thunk alignment | ILT and IAT 8-byte aligned | same | same |
| Relocations | DIR64 (`IMAGE_REL_BASED_DIR64=10`) | same | same |
| `.pdata` | 256 sorted, non-overlapping runtime-function records | same | same |
| `.xdata` | 256 aligned Version 1 unwind records | same | same |
| Stack reserve / commit | 64 MiB / 64 KiB | 64 MiB / 64 KiB | 64 MiB / 64 KiB |

The four unique import DLLs are KERNEL32.dll, USER32.dll, D3D11.dll and DXGI.dll. The independent parser validated the PE signatures and architecture, exact section order, header fields, mapped/aligned import tables and named imports, relocation block contents, sorted/non-overlapping runtime-function ranges, mapped unwind records, Version 1 headers and unwind-code slot bounds. All three images passed. Stage2/Stage3 are byte-identical, not merely semantically equivalent.

### Disposition, ownership and documentation-bearing successor

**TECHNICAL QUALIFICATION PASS; DEFER / NOT ACCEPTED pending owner review.** The exact code/test HEAD `556389d4d692b9eb46cbedccb6367ffe9a7611e8` now satisfies the four Windows workflow gates, 15/15 Stage8C2 checks, reproducible bootstrap fixed point, fixture parity, and independent final artifact/PE audit.

This documentation append creates a new exact HEAD. It is not qualified by the preceding four runs. Trigger and verify the same four Windows Server 2022 workflows on the documentation-bearing successor SHA, then record those successor run IDs and artifact hashes before claiming the docs-bearing HEAD is requalified.

PR #287 must remain OPEN / DRAFT / UNMERGED for owner review. No merge, default-branch promotion, release, or owner acceptance is implied. The default branch and PRs #270–#286 remain untouched.

## Milestone 9A — Named PE/IR Architecture Functions and Native JIT/AOT (2026-12-31)

**Disposition: DEFER / NOT ACCEPTED.** PR #288 remains OPEN / DRAFT / UNMERGED. The implementation is not eligible for acceptance: the self-hosted Stage3 native JIT execution backend is explicitly fail-closed and deferred, and the documentation-bearing HEAD has not completed its four-run Windows Server 2022 qualification and independent artifact audit.

- Repository: `Sharnou/Sharnou-Compiler`.
- Branch: `milestone-9a-jit-aot-pe-modules-20261231`.
- Required parent: Stage8C2 fixed-point HEAD `14ef20c112c62cf14780375d84334f2f9f93ddca`.
- Candidate source/test HEAD immediately before this documentation append: `27292d25942442a88408ae4ef0f0b15b9da67a99`.
- Draft PR: #288, targeting `stage8c2-selfhost-bootstrap-20261229`; no default-branch change and no changes to PRs #270–#287.

### Implemented source surface

Stage0 `Stage0/SharnouCompiler.ps1` exposes `Verify-TypedIR`, `Emit-PeUnwindInfo`, `Resolve-ModuleImports`, `Emit-PeImportTable`, and explicit `-EmitMode AOT|JIT`. The host JIT loader in `Stage0/NativeJitRuntime.ps1` performs AMD64 PE image validation, RW allocation and section mapping, DIR64 relocation processing, Win64 import binding, dynamic function-table registration, W^X protection transitions, instruction-cache flush, in-process entry invocation, and cleanup/unregistration. The self-hosted modules expose `Stage9AVerifyTypedIR`, `Stage9AEmitPeUnwindInfo`, `Stage9AResolveModuleImports`, and `Stage9AEmitPeImportTable`; the Stage1 CLI defaults to AOT and accepts `--emit-mode=aot` / `--emit-mode=jit`. The self-hosted import resolver now checks the exact per-DLL symbol allowlist, canonical DLL-name offsets, zero descriptor timestamp/forwarder fields, bounded Hint/Name records, and aligned ILT/IAT thunks; the Stage0 JIT suite also includes an unresolved named-symbol rejection case.

### Self-hosted JIT limitation

`Compiler/JitRuntime.sharnou` does **not** yet implement the self-hosted native JIT loader. `Stage9AJitExecuteNative` validates its input bounds and then returns false; the Stage1 JIT CLI exits 22 and explicitly refuses AOT fallback. The test records this as DEFER, not PASS. Consequently, Stage0 host JIT source implementation and self-hosted AOT work do not satisfy the requested Stage3 JIT execution parity. Required remaining work includes position-independent image mapping, relocation and IAT binding, W^X, dynamic unwind registration/deletion, Win64 ABI entry invocation, and guaranteed cleanup in the self-hosted runtime.

### Stage8C2 regression found while integrating the expanded module set

At source/test HEAD `f7bccacb233430a7719ba323e2e678ea48486df0`, cumulative push run `52868783389` / job `163668645710` failed in `Tests/Test-Stage8C2.ps1`: Stage1 exited 18 with `Stage1: IR lowering failed.` Stage0 had successfully emitted Stage1Compiler.exe, and the eleven-module deterministic bundle had 440,845 bytes (SHA-256 `5A88323E3E0C346929123EE7A9E480FA2B462C565C75E6AA9A07F3290E041FFA`). Stage2 and Stage3 were not emitted; the following Milestone 9A test could not find Stage3Compiler.exe, so its 426-byte failure artifact is not executable/JIT qualification evidence.

Source inspection identified the fixed-capacity cause: `Stage8BFullCreateFunctions` rejected the function table at `index>=256` (error code 238), while the expanded compiler bundle contained 267 top-level function declarations. The prior function-table slice held only 256 twenty-cell records. The subsequent source commits expand the table to 320 functions, shift every downstream workspace region by 1,280 Int64 cells, increase workspace storage from 3,250,496 to 3,251,776 cells, align verifier/codegen/PE/JIT bounds to 320, and enlarge Stage1's runtime-function buffer to 1,280 Int64 cells. The Milestone 9A test now asserts the synchronized capacity and workspace contract. This is a source-level root-cause correction; it must be proven by the final exact-HEAD Windows runs.

### Qualification and acceptance gates

The source/test candidate HEAD `27292d25942442a88408ae4ef0f0b15b9da67a99` has not been accepted on the basis of the earlier `f7bccac` failure or any superseded/in-flight workflow. The documentation commit below is itself a new HEAD and must be validated by all four Windows Server 2022 workflow lanes: push cumulative M1–M6/ABI/Stage7A–8C2/M9A, push Stage7A–8C2/M9A, pull_request cumulative, and pull_request Stage7A. All four must complete SUCCESS for the same documentation-bearing SHA. Download and independently audit the resulting Stage8C2 and Milestone9A artifacts; verify Stage1→Stage2→Stage3 fixed-point byte equality, Stage0/Stage3 AOT fixtures and PE unwind parity, and Stage0 JIT fixtures. Report the Stage3 JIT limitation as DEFER until a real in-process self-hosted backend has independent runtime evidence.

No milestone ACCEPT, promotion, merge, release, or default-branch change is authorized by this record. Continue using DEFER / REVISE / EXCLUDE until required outputs are inspected against explicit criteria and the owner reviews the evidence.

Import-table hardening after the initial documentation candidate: `Stage9APeImportNameEquals` now restricts each of the nine import groups to its exact reviewed symbol sequence; descriptor `TimeDateStamp` and `ForwarderChain` must be zero; each descriptor must point to its canonical DLL-name record; and Hint/Name entries must remain inside the bounded 640–1791-byte name-table area. The KERNEL32.dll string-bound check includes its trailing NUL. `Test-Milestone9A.ps1` checks that the self-hosted resolver calls the exact-symbol validator and mutates a valid PE's first imported symbol to confirm the Stage0 JIT loader rejects an unresolved API before execution. This hardening is source-level until final Windows CI evidence is inspected.

### Final source refinement before exact-head qualification — 2026-12-31

Source/test HEAD `5b631af5e474971edbd87ed13970f22c877a0cc1` adds a deterministic per-DLL import-symbol allowlist for all nine fixed import groups, validates canonical DLL-name offsets and zero `TimeDateStamp` / `ForwarderChain` descriptor fields, bounds Hint/Name records to the designated `.idata` name-table region, and retains 8-byte ILT/IAT alignment checks. The KERNEL32.dll NUL-terminator extent is corrected. `Tests/Test-Milestone9A.ps1` adds a static call-path assertion for this resolver and a Stage0 JIT negative test that changes the first valid named import to an unresolved symbol and verifies rejection before execution.

This source refinement is not qualified from inspection alone. The following documentation commit creates a new exact HEAD; all four Windows Server 2022 workflows and an independent artifact audit must run against that documentation-bearing SHA. Continue to mark self-hosted Stage3 JIT as DEFER because `Compiler/JitRuntime.sharnou` remains an explicit fail-closed stub.

### IR workspace direct-offset audit correction — 2026-12-31

A full-tree scan found that expanding the self-hosted function table required shifting not only typed workspace slices but also direct arithmetic expressions against the workspace base. At source HEAD `c5a2b3024832b4c5e3f8cc29a6778008ed3ccc3e`, all eight direct-address expression patterns in `Compiler/IrBuilderFull.sharnou` were shifted to the new workspace layout: function table base 64→6464 (two sites), local table 2069568→2070848 (two sites), instruction table 103488→104768 (three sites), block table 5184→6464 (one site), and register type table 2151488→2152768 (one site). A scan of every `Compiler/*.sharnou` file found no remaining old base-offset slice, direct arithmetic, or 3,250,496-cell workspace guard. This is a source-level integrity check; the final documentation-bearing HEAD still requires all four Windows Server 2022 lanes and exact-head artifact inspection.


### Stage0 single-body integrity repair and cache/game AOT additions — 2026-12-31

At source/test HEAD 5563b45f4f076fdab463044f07227c5f2c4a9539, Stage0/SharnouCompiler.ps1 was normalized back to one coherent script body (6,123 lines) after a malformed intermediate revision had repeated compiler bodies. Independent source inspection now finds exactly one each of Verify-TypedIR, Emit-PeUnwindInfo, Emit-PeImportTable, and Get-SharnouM9AJitCacheIdentity. The clean file retains the Stage0 native JIT path, AOT path, four named architecture functions, and the additional deterministic JIT-CACHE path.

The supplementary host-side JIT cache uses a content-addressed identity over normalized root/module source closure, Stage0 compiler build SHA-256, and target identifier. Cold runs perform lowering/codegen/link and persist a PE, typed-IR JSON and manifest with SHA-256/length binding; warm runs revalidate these artifacts before execution and explicitly report that lowering/codegen/link were skipped. This cache mode is distinct from the required in-memory -EmitMode JIT; it is not claimed as the self-hosted Stage3 JIT backend.

The M9A test suite also independently verifies on-disk Stage2/Stage3 fixed-point hashes, validates the standalone Stage0/Stage3 game-loop AOT executables, checks their six-section layout and import closure, compares stdout/exit status, and fingerprints .pdata/.xdata.

The self-hosted Stage3 JIT limitation remains DEFER / NOT ACCEPTED; Compiler/JitRuntime.sharnou still refuses execution with exit 22 rather than falling back to AOT.

All additions remain source-level pending proof. The new documentation-bearing HEAD must be tested by all four Windows Server 2022 lanes (push cumulative, push Stage7A, PR cumulative, PR Stage7A) at one exact SHA. Require zero failed steps, inspect Stage8C2 and M9A JSON evidence, verify Stage2/Stage3 byte identity, independently audit all PE/import/unwind artifacts and compare all four workflow artifact payloads. A prior source SHA, cancelled run, or documentation-ancestor run is not qualification evidence for the final HEAD.


### Milestone 9A — latest Stage0 cache/AOT integration refinement — 2026-12-31

Latest source/test candidate before this documentation update: `25d26be8a104bb01e317734349ce913e2f8ece01`, branch `milestone-9a-jit-aot-pe-modules-20261231`, PR #288, exact Stage 8C-2 base `14ef20c112c62cf14780375d84334f2f9f93ddca`.

Additional correction: the canonical KERNEL32/USER32/D3D11/DXGI import sets are now bound in the common compile path so both source compilation and AST-free `-CompileIRJsonPath` compilation can use the same PE import emitter. AST-free typed-IR compilation calls `Verify-TypedIR` before `Resolve-ModuleImports`; source-mode and JIT-cache hit paths preserve the same ordering. This closes the missing-import-set regression discovered during the Stage 8C-1 inherited test lane.

The Stage0 source remains one coherent body. JIT-cache output is a PE + SharnouIR.v2 typed-IR JSON + manifest triplet; each image/IR byte sequence is SHA-256/length bound in the manifest. Cold/hot tests compare stdout/stderr/exit codes and the exact cache key, normalized source digest and compiler build digest. Stage0 and Stage3 game-loop AOT binaries are independently PE-verified and natively executed; import descriptors are checked against all four engine DLLs, and .pdata/.xdata fingerprints and on-disk Stage2/Stage3 SHA-256 equality are compared.

The four Actions runs for source candidate `25d26be8a104bb01e317734349ce913e2f8ece01` were created but were still PENDING with no jobs assigned at the time of this update: push cumulative `52875354340`, push Stage7A lane `52875354287`, PR cumulative `52875361809`, and PR Stage7A lane `52875361758`. The following documentation commits create a newer candidate SHA, so these prior-SHA runs cannot qualify the final branch head. Poll the four final-head lanes at 5–10 second intervals, inspect all job steps/logs and download the exact-head artifacts before recording a disposition.

**Disposition remains DEFER / NOT ACCEPTED.** `Compiler/JitRuntime.sharnou` is still a fail-closed Stage3 native-JIT stub (exit 22, no AOT fallback). Stage0 host JIT and JIT-CACHE, plus Stage0/Stage3 AOT, do not satisfy self-hosted Stage3 JIT execution parity. PR #288 and Issue #8 retain this blocker. Keep PR #288 OPEN / DRAFT / UNMERGED; do not promote, merge, or modify the default branch.


### Milestone 9A inherited Stage 8B / 8C-1 root-cause correction — 2026-12-31

Code candidate before this documentation update: `1bd0889766904c20c32012ca09327e800cd4420f`; PR #288 remains stacked on `14ef20c112c62cf14780375d84334f2f9f93ddca` and OPEN / DRAFT / UNMERGED.

**Stage 8B and Stage 8C-2 lowering root cause found and corrected in `Compiler/IrBuilderFull.sharnou`.** Function records begin at `workspace[64..6464]`; block records begin at `workspace[6464..104768]`. `Stage8BFullSetCurrent` had incorrectly written function field 15 at `workspace[6464 + fnIndex*20 + 15]`, i.e. into the block table, leaving the current-function block at `-1`. The same bad base was used by `Stage8BFullLowerBranchCondition` when reading the current block. Both accesses now use `workspace[64 + fnIndex*20 + 15]`. This explains the previously observed Stage 8B `REJECT_LOWERING ... 274` (a generic phase marker retained when the later instruction append sees no current block) and Stage 8C-2 alloca error 231 (the current block check rejects `-1`). The block table's own offset remains 6464; only the function-record field access was corrected.

**Stage 8C-1 static invariant root cause found and corrected in `Tests/Test-Stage8C.ps1`.** The test still asserted the earlier IR workspace size/ranges. It now asserts the actual current layout: workspace size 3,251,776 Int64 values; instruction region `104768..1939776`; register-type region `2152768..3201344`; struct region `3201344..3201856`; fields region `3201856..3208000`. Register-count limits, instruction-count bounds, ABI checks, verifier checks, and PE checks were not relaxed.

The previous exact-head failures also showed Milestone 9A's prerequisite artifact was absent only because Stage 8C-2 had failed earlier in the cumulative workflow. New exact-head Windows Server 2022 push and PR workflows have been queued for the corrected source.

**Stage3 native JIT remains a separate blocking gap.** `Compiler/JitRuntime.sharnou` is still a fail-closed placeholder (error 901); Stage1 `--emit-mode=jit` exits 22 without AOT fallback. Stage0's host JIT/JIT-CACHE implementation does not satisfy self-hosted Stage1/2/3 JIT, and a working self-hosted `--emit-mode=jit-cache --cache-dir` path has not been delivered. Do not claim Stage3 JIT/JIT-cache parity or accept Milestone 9A on the basis of Stage0 tests.

**Disposition: DEFER / NOT ACCEPTED.** Exact-head CI on the corrected source and subsequent final documentation-bearing SHA must be inspected. Keep PR #288 OPEN / DRAFT / UNMERGED. No promotion, merge, or default-branch change is authorized.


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


## Milestone 9A Stage1 array-bound correction and engineering-skill installation — 2026-12-31

Branch: `stage8c2-selfhost-bootstrap-20261229` · PR #287 · base `stage8c1-selfhost-codegen-pe-20261225` at `b8c6b2a77fc280ea14ba7ccac4e2cb2421022a17`. PR remains OPEN / DRAFT / UNMERGED.

### 11-module Stage1 → Stage2 exit-1 diagnosis

The earlier 10-module / 11-module artifact comparison isolated the missing capacity as the self-hosted x64 function-offset array, not the token, AST, symbol, IR, label, fixup, or PE section buffers. The 10-module baseline has 255 declared functions; the 11-module bundle has 269. Each lowered function consumes two Int64 entries in `functionOffsets`. A 512-entry backing array therefore supports only 256 functions even though the code generator accepted up to 320. The 11-module compiler bundle exceeded the actual offset storage while generating Stage2.

Commit `5843adadc4406986176ad814c5acfebe99ccdd9b` corrects the shared capacity contract:
- Stage1 allocates 640 Int64 function-offset slots (320 × 2).
- CodeGenX64 validates both the 640-slot minimum and `functionCount * 2 <= len(functionOffsets)` before indexed writes.
- JitRuntime's corresponding precondition is synchronized at 640 slots.
- Stage0 uses its growable runtime-function collection and now fails closed above 319 declared functions, leaving the 320th PE runtime-function row for the synthetic entry.
- The test checks the Stage0/Stage1/backend bound consistency.

This is a source-level diagnosis and patch, not a Windows runtime pass. Commit `d4b4975ebd2a0265fa85707d74fd67ef1127dfdc` adds a locked 257-function reproducer with expected output 257 and integrates execution plus PE verification into `Tests/Test-Stage8C2.ps1`. The complete 11-module bootstrap is still the decisive test; the small fixture only crosses the former 256-function boundary.

### Five compiler engineering skills installed

Commit `d4b4975ebd2a0265fa85707d74fd67ef1127dfdc` adds:
- `Skills/abi-frame-guard/SKILL.md`
- `Skills/pe-header-audit/SKILL.md`
- `Skills/stage0-selfhost-gate/SKILL.md`
- `Skills/ir-codegen-regression/SKILL.md`
- `Skills/perf-budget-triage/SKILL.md`
- `Tools/Invoke-CompilerSkills.ps1`, wired after Test-Milestone9A in `Test.ps1` and into both Windows Server 2022 workflows with a dedicated evidence artifact.

The skills define executable ABI/unwind, independent PE, 11-module fixed-point, regression-discipline, and performance/readability checks. Commit `f66c6a77e023e017f95f5fe5f2294aec794e4288` ensures the workflow uses PowerShell 7 for the combined suite and the skills harness discovers `pwsh` from PATH. The harness has not yet been observed executing successfully on a Windows runner; its requested 5/5 result is NOT YET VERIFIED.

### Current exact-head Windows workflow queue

The current source/test/head before this documentation update is `f66c6a77e023e017f95f5fe5f2294aec794e4288`. GitHub reports four exact-head Windows Server 2022 workflows as PENDING with no jobs assigned at the latest poll:

| Event | Lane | Run | State |
|---|---|---:|---|
| push | Milestone 6 cumulative | 52898185647 | PENDING |
| push | Stage 7A cumulative | 52898185639 | PENDING |
| pull_request | Milestone 6 cumulative | 52898190301 | PENDING |
| pull_request | Stage 7A cumulative | 52898190298 | PENDING |

These runs have not produced job logs or artifacts; do not infer success or failure from pending state. This documentation commit creates a new HEAD and therefore does not qualify this source SHA. All four workflows must be re-triggered and inspected on the final documentation-bearing HEAD, including every step, Stage8C2/M9A manifests and exact-head artifacts. Download and independently audit all available PE/executable artifacts; verify on-disk Stage2/Stage3 SHA-256 and raw-byte equality.

### Stage3 JIT/JIT-cache remains blocked

`Compiler/JitRuntime.sharnou` remains the error-901 / exit-22 fail-closed placeholder. Stage1 `--emit-mode=jit` does not execute native code and there is no self-hosted Stage3 `--emit-mode=jit-cache --cache-dir` implementation. Stage0 PowerShell/.NET JIT/JIT-CACHE and Stage0/Stage3 AOT tests do not meet the requested self-hosted in-process JIT behavior. The requested VirtualAlloc/VirtualProtect/VirtualFree, instruction-cache flush, LoadLibraryA/GetProcAddress binding, dynamic RtlAddFunctionTable/RtlDeleteFunctionTable registration, executable-memory transition, direct Win64 ABI invocation and content-addressed PE cache are NOT IMPLEMENTED / NOT QUALIFIED. No positive Stage3 JIT or JIT-cache test result is claimed.

### Disposition

The function-offset source correction and five-skill source/harness installation are REPOSITORY PRESENT / STATIC REVIEWED. The 11-module deterministic bootstrap, Stage2/Stage3 fixed point, five skills 5/5 runtime result, all-four exact-head Windows CI, and independent final artifact audit remain NOT QUALIFIED pending the Windows runs. Native Stage3 JIT and JIT-cache remain DEFERRED. Overall Milestone 9A disposition: **DEFER / NOT ACCEPTED**. No merge, promotion, release, or default-branch change is authorized.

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


## 2027-01-01 — PR #287 Stage8C2 semantic/ABI and pass-isolation repair

Scope remained strictly `Sharnou/Sharnou-Compiler` branch `stage8c2-selfhost-bootstrap-20261229`, PR #287, based on `stage8c1-selfhost-codegen-pe-20261225` at `b8c6b2a77fc280ea14ba7ccac4e2cb2421022a17`. No new PR was created; the default branch and PRs #270–#286 were not modified. PR #287 remains OPEN / DRAFT / UNMERGED.

### Source-level diagnosis and changes

The exact Stage8C2 bundle from run `53004086158` was downloaded and hashed: 512,223 bytes, SHA-256 `e650c38248c27e44b1c9d664adca9e930719eefac478a05353ffca67367c1249`. In `Compiler/JitRuntime.sharnou`, the `VirtualFree(base,0 as UInt64,32768 as UInt32)` cast starts at bundle byte offset `484367`. Stage1 Sema's old numeric predicate stopped at semantic type code 11, excluding UInt64 code 12; the cast verifier consequently rejected this valid Win64 SIZE_T expression (error 49 inferred from the source branch; the original run did not emit the later failure-only diagnostic). The Sema Win64 API table also used signed Int64/Int32 codes where the declared Win64 APIs require UInt64/UInt32. Both the numeric/type-layout predicates and exact unsigned API parameter/return mappings were corrected. The separate IR type-code domain was not changed.

Additional source corrections:
- Stage0 builtin registry now exposes CreateProcessA, GetExitCodeProcess, GetStdHandle, WaitForSingleObject and CloseHandle, matching existing Win64 ABI/import specifications.
- `Stage1RunCachedExecutable` now uses UInt8 storage for Ptr<UInt8> API boundaries, explicitly converts Byte path bytes, and uses a scalar UInt32 for GetExitCodeProcess output; this avoids the unsupported UInt32[] array allocation.
- The Stage8C2 RtlAddFunctionTable test oracle now expects DWORD/UInt32 (Sema code 10), not signed Int32 (code 9), for EntryCount while retaining Ptr<UInt8> BaseAddress.
- Stage8C2 tests now lock UInt64 numeric/layout semantics and exact unsigned Win64 signatures.
- `Tools/Invoke-CompilerSkills.ps1` now statically checks Stage1 and Stage0 pass order and rejects GUI/windowing calls or editor/view-state references in compiler-pass modules.

### Evidence and current disposition

The earlier exact-head run `53063457677` on intermediate candidate `0abd16708d7c1973e900ff1f236b9d7af24a748f` produced Stage8C2 evidence FAIL (5/7 checks): Stage0 rejected the unsupported UInt32[] array in `Stage1RunCachedExecutable`, and the test oracle still expected signed Int32 for RtlAddFunctionTable EntryCount. Both defects were subsequently corrected on the same PR #287 branch. That intermediate evidence is diagnostic only and is not qualification.

Stage0's legacy host still performs some type/scope/ownership checks during AST construction; its post-parse IR verification is explicit, but a wholly separate Stage0 AST Sema pass remains an architectural limitation. Stage1 has the explicit Lexer -> Parser -> Sema/ownership -> typed-IR lower -> Verify-TypedIR -> codegen -> PE/JIT linker order. The new static pass-isolation guard does not itself prove runtime correctness.

The final documentation-bearing HEAD still requires four exact-head Windows Server 2022 workflows to complete SUCCESS with zero failed steps, followed by download and independent inspection of all PE/JIT/cache/bootstrap artifacts. Do not treat intermediate green/pending runs as final qualification. Stage3 native JIT and JIT-cache positive execution, CACHE_MISS/CACHE_HIT and tamper rejection remain unqualified; standalone AOT and inherited suites must be verified from final-head artifacts. **Disposition: DEFER / NOT ACCEPTED.** Do not merge, promote or release.


## Correction — Stage3 JIT/JIT-cache implementation is present in the current PR #287 source (2027-01-01)

The preceding historical 2026-12-31 audit sections describe earlier candidate heads and must not be read as the current implementation state. On the current PR #287 source, `Compiler/JitRuntime.sharnou` contains `Stage9AJitExecuteNative`: it preflights imports, allocates a bounded in-memory image, copies/relocates PE sections, binds imported symbols, registers runtime-function unwind metadata with `RtlAddFunctionTable`, changes page protections, flushes the instruction cache, invokes the entry through `sh_jit_invoke`, and unregisters/frees resources on cleanup. `Compiler/SharnouStage1.sharnou` wires `--emit-mode=jit` to that native path.

The same Stage1 CLI now parses `--emit-mode=jit-cache --cache-dir`. It builds a cache identity from normalized source, compiler image and target; computes SHA-256 digests; verifies cached PE and manifest before a hit; emits `STAGE1_JIT_CACHE: CACHE_MISS` or `CACHE_HIT`; writes and read-back-verifies a PE/manifest on miss; and launches the cached PE with inherited standard handles. The tamper path rejects a modified cached PE before execution. `Tests/Test-Milestone9A.ps1` contains source/runtime assertions for Stage3 JIT parity, cache miss/hit, tamper rejection, invalid-source rejection and standalone Stage3 Game AOT.

This is an implementation/source-and-test observation, **not a qualification claim**. The final exact-head Windows Server 2022 workflows must execute those tests successfully, including positive and negative native JIT, cache miss/hit/tamper rejection, standalone Game AOT, all inherited suites and 5/5 skills. Downloaded PE/JIT/cache/bootstrap artifacts still require independent audit. Milestone 9A remains DEFER / NOT ACCEPTED until that evidence is inspected.


## Final source delta before documentation snapshot — 2027-01-01

The Stage1 `CreateDirectoryA` call now receives a null-terminated UInt8 buffer copied from the Byte CLI slice, so the pointer type matches the Win64 declaration. The compiler-skills pass-order guard now uses Stage0's last execution-site occurrences for the verifier/import/PE-emitter checks; static review confirms the Stage0 and Stage1 token order and zero GUI/windowing calls or editor-state references in the 11 compiler pass modules. Stage0's game-UI API emission is backend code generation for target games, not compiler editor state.

Source candidate before this documentation snapshot: `fadb1783b430aaa3f65f6a3becaf97aa0faf9bb7`. Its four pre-documentation exact-head Windows workflows are pending and are not qualification. The new documentation snapshot commit must itself receive four fresh Windows Server 2022 runs, then raw artifact download and independent audit. No source changes are planned beyond fixes required by that evidence. Keep PR #287 OPEN / DRAFT / UNMERGED; DEFER / NOT ACCEPTED.
 
## 2027-01-02 — PR #287 Milestone 9B shader pipeline and qualification boundary

Repository: Sharnou/Sharnou-Compiler  
Branch: stage8c2-selfhost-bootstrap-20261229  
PR: #287 (must remain OPEN / DRAFT; base stage8c1-selfhost-codegen-pe-20261225 at b8c6b2a77fc280ea14ba7ccac4e2cb2421022a17)  
Pre-documentation source checkpoint: c1663c0bc0290e4f1562fc0d8a0cb04b0f1df6ef

### Prior exact-head failure analysis

The four completed workflows for 1a552dfe80bf630d9b14d5fd782eb24c053edb3e were inspected through their raw Windows Server 2022 logs (push M6 53189204233, push Stage 7A 53189204150, PR M6 53189208628, PR Stage 7A 53189208494). The repeated Milestone 9A failure was the fixture's bare sh_process_exit(77) statement: the Stage0 parser interpreted it as assignment to an undeclared variable. The fixture was changed so the compiler no longer parses that statement form; the test still independently requires the native JIT indirect-call probe to print a positive process ID. The compiler skills runner's PowerShell automatic $Args collision was corrected by naming the parameter ArgumentVector and passing ProcessStartInfo.ArgumentList entries.

### Milestone 9B source additions and repairs

The PR branch adds Compiler/ShaderCompiler.sharnou as the twelfth self-hosted compiler module, Stage0/ShaderCompiler.ps1, Stage0 command-line entry points, Tests/Test-Milestone9B.ps1, Test.ps1 integration and both Windows workflow integrations. The Stage0 shader host uses real d3dcompiler_47.dll D3DCompile and checks the returned DXBC container, exposes a DXC probe which requires dxc.exe plus dxcompiler.dll and reports DXC_UNAVAILABLE when the toolchain pair is absent, and exposes a D3D11 WARP constant-buffer allocation path. The PowerShell Reflection.Emit bootstrap was repaired to use AssemblyBuilder.DefineDynamicAssembly, compatible with the PowerShell 7/.NET host targeted by CI.

The self-hosted driver exercises vertex, pixel and compute HLSL templates, emits three SPIR-V 1.3 binary streams, runs the HLSL cbuffer placement algorithm and writes Stage0/Stage3 parity artifacts. The canonical HLSL stage examples were brought into semantic alignment with their corresponding SPIR-V proof modules: vertex float4 position pass-through, pixel texture sampling multiplied by a tint cbuffer, and compute storage-image output of a constant float4. The pixel SPIR-V stream now carries OpMemberName for the tint member. Test-Milestone9B.ps1 checks HLSL stage contracts and SPIR-V instruction boundaries, execution models, operations and relevant Location, Binding, DescriptorSet, Block and Offset decorations.

The CBuffer test case is expected to lay out Vec3 at 0, Float32 at 12, Vec2 at 16, Mat4 at 32 and Float32[3] at 96, with the 8-byte gap at 24 and total size 144 bytes. These are source/test expectations until exact-head Windows outputs are available.

### Explicit implementation boundary — not full general-purpose Shader IR lowering

The current ShShaderEmitHlsl and ShShaderEmitSpirv entry points select canonical, stage-specific proof templates. ShaderModule, ShaderInput, ShaderOutput, ShaderCBufferBinding, ShaderOperation and ShaderResourceBinding validation contracts are present, but arbitrary record-driven shader lowering is not yet connected to those emitters. The Sharnou language frontend does not yet have general inline shader-definition syntax. The SPIR-V output is selected from checked-in deterministic stage templates, not constructed from arbitrary ShaderModule operations or resource graphs.

Stage3's current cbuffer evidence is a 100-byte fixed test record containing offsets, sizes and padding; the test reader supplies fixed field names externally. It does not yet prove that field names and type names are emitted by Stage3 and match Stage0 metadata byte-for-byte. Stage0 CBuffer reflection currently accepts a JSON field description rather than reflecting arbitrary compiled Sharnou struct declarations. The current WARP scope is ID3D11Buffer constant-buffer creation, not live creation/execution of all three shader stages. These gaps prevent Milestone 9B from being described as a complete general-purpose shader compiler or GPU pipeline.

### Qualification state at source checkpoint

The four workflow runs for source checkpoint c1663c0bc0290e4f1562fc0d8a0cb04b0f1df6ef were pending with no jobs returned at the last poll: push Stage 7A 53236247314, push M6 Baseline 53236247292, PR Stage 7A 53236252394, PR M6 Baseline 53236252407. They have no artifacts available for independent audit. Later source edits and this documentation update produce a different HEAD; only runs whose head SHA equals the final documentation-bearing HEAD qualify.

No exact-head 4/4 result, no artifact download/independent PE/JIT/cache/shader audit, and no DXC host result are asserted here. Do not promote this milestone based on source presence, plan text, pending runs, or generated workflow declarations.

### Disposition

Milestone 9B: DEFER / NOT ACCEPTED. PR #287 remains open and draft. Keep the general record-driven HLSL/SPIR-V lowering, true field-name/type metadata parity, exact-head 4/4 Windows qualification and raw artifact audit as blocking acceptance gates.


## 2027-01-02 — PR #287 Milestone 9B prepared-commit integration and test repair

### Repository identity and changes

Repository: `Sharnou/Sharnou-Compiler`  
Branch: `stage8c2-selfhost-bootstrap-20261229`  
PR: [#287](https://github.com/Sharnou/Sharnou-Compiler/pull/287), OPEN / DRAFT / UNMERGED  
Base: `stage8c1-selfhost-codegen-pe-20261225` @ `b8c6b2a77fc280ea14ba7ccac4e2cb2421022a17`  
Starting branch HEAD inspected: `af3478af3d1770826a1c695322c6b673baf86b52`

The existing branch was fast-forwarded (no new PR or branch) to prepared commit `5119c9760f276e334296f1b9eb69b12ceb1b8696`. That commit:

- Repairs Milestone 9A Stage0/Stage3 unwind semantic fingerprint comparison while retaining per-image prologue/allocation validation.
- Adds the `@` lexer token, AST node kind 41, parser support for `@shader(stage = vertex|pixel|compute, entry = "...")`, and semantic checks for allowed stage and matching annotated function name.
- Excludes annotation AST declarations from the normal top-level Sema/full-IR statement pass.
- Adds `ShShaderSSAResultType`, `ShShaderSSAValidTypes`, `ShShaderSSAAppend`, and `ShShaderSSAValidateGraph` over fixed-width 8-word operation records; tests manually append example operations.
- Fixes explicit Byte casts in the Milestone 9B test driver.

The prepared commit did not lower annotated function bodies to ShaderOperation. The normal self-hosted AOT tests establish annotation acceptance and function execution only; they do not establish shader AST lowering.

### CI defect found and repaired

On exact prepared head `5119c9760f276e334296f1b9eb69b12ceb1b8696`, the push and PR Stage7A workflow combined `Test.ps1` steps failed, and independent Stage8A checks failed. The PR M6 lane also reported Stage8A failure after its earlier Stage7A–Stage7E checks passed. Stage7D and Stage7E independent steps passed in the Stage7A lanes. The Stage8A fixture still called `@` an invalid character and expected `REJECT_LEXER`, even though `@` had become a token to support annotations. Static source/test comparison identified this as a mismatch consistent with the failed step summaries; the raw job-log download was unavailable while those jobs remained active, so this diagnosis is not represented as a confirmed log-level cause.

The regression oracle was updated in commit `4bfdf60f26a71d075e8d02740ed8c540d474efd1`: the Stage0 reference token map now includes `'@'=128`, and the fixture now expects parser rejection for `let x = @;`. This preserves a negative test for an invalid annotation marker in expression context rather than weakening the test. That fix still requires exact-head Windows confirmation.

The four Actions runs on `5119c9760f276e334296f1b9eb69b12ceb1b8696` were still active when the source-repair commit superseded them:

- Push Stage7A: run [53310796599](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/53310796599), job `165097305356` — combined suite failed; Stage7D and Stage7E independent steps passed; Stage8A independent step failed; later Stage8B step was still running at last detailed poll.
- Push M6 baseline: run [53310796649](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/53310796649), job `165097305736` — M1–M6 baseline passed; later stages were still executing/skipping as the workflow progressed.
- PR Stage7A: run [53310803081](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/53310803081), job `165097322011` — combined suite failed; independent Stage7D and Stage7E passed; Stage8A independent step failed; later Stage8B step was still running at last detailed poll.
- PR M6 baseline: run [53310803093](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/53310803093), job `165097322021` — M1–M6, stack probe, ABI planner, Stage7A–Stage7E checks passed; Stage8A failed and Stage8B was skipped before Stage8C-1 continued under `if: always()`.

The four runs triggered for the Stage8A test-repair head `4bfdf60f26a71d075e8d02740ed8c540d474efd1` were push Stage7A [53311547597](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/53311547597), push M6 [53311547623](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/53311547623), PR M6 [53311552470](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/53311552470), and PR Stage7A [53311552437](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/53311552437). All four were pending without assigned jobs at the last poll. They are pre-documentation runs and cannot qualify the final documentation-bearing HEAD.

### Milestone 9B implementation boundary — still blocking

1. **AST -> SSA:** no traversal of annotated function bodies exists in either Stage0 or Stage3 to derive typed `ShaderOperation` instructions. Current operation test records are constructed manually.
2. **Record-driven HLSL/DXBC and SPIR-V:** `ShShaderEmitHlsl` still emits fixed canonical stage strings. `ShShaderDecodeSpirvBase64` still chooses fixed embedded Base64 modules. The validated ShaderModule/interface/cbuffer/resource/SSA record contracts are not fed to a general lowering/serialization backend. Stage0 D3DCompile is authentic for supplied HLSL, but that is separate from record-driven generation. Genuine DXC DXIL remains optional only when both DXC executable and DLL are present; otherwise record `DXC_UNAVAILABLE`.
3. **Source-derived CBuffer reflection:** Stage0 `Reflect-CBufferLayout` accepts JSON field descriptions; self-hosted reflection accepts primitive type-code and array-count slices. The test injects fixed names and expected offsets/sizes/padding. Actual Sharnou struct AST/IR field names and types are not serialized identically by Stage0 and Stage3.
4. **Full WARP execution:** current WARP coverage creates an ID3D11Buffer constant buffer. It does not bind/execute VS+PS shaders with input layout/vertex buffer/render target/staging readback or dispatch CS through a UAV and assert GPU-written values.

### Documentation and final qualification

The development plan was updated in commit `5c19ea99fe1f57fbb6f8e4e503ba7106448b850d` and CI stage-order wording was clarified in `cccb018ae9335c47db5fc3e249c315e19a6b6b65`; the issue register was updated in `9afa38e391557dba6f101c7c17f0304e4627a52a` and then qualified to distinguish static diagnosis from unavailable raw logs in `cf5b6d53258310b51ca1d4755e7d95d87adaf3d2`; README was updated in `f65acaf5d7b0cdc7bfae731bd05455d8838a0ef4`. This session-state file is being updated last so its new commit is the documentation-bearing HEAD. Its commit is the documentation-bearing HEAD; only Actions runs whose `head_sha` equals that exact final commit can qualify. Require four of four exact-head Windows Server 2022 workflows to complete SUCCESS with zero failed steps. Then inspect raw logs and steps, download every applicable artifact, independently audit PE/JIT/cache/bootstrap/shader/WARP outputs, verify Stage2Compiler.exe SHA-256 equals Stage3Compiler.exe SHA-256, verify compiler skills 5/5, and compare uncompressed push/PR ZIP payloads. No artifact audit or 4/4 final-head result is claimed here.

### Disposition

Milestone 9B: **DEFER / NOT ACCEPTED**. The AST->SSA, record-driven HLSL/SPIR-V, source-derived Stage0/Stage3 reflection, and full WARP graphics/compute execution requirements are not complete. Keep PR #287 OPEN / DRAFT / UNMERGED. Do not merge, release, promote to default, accept Milestone 9B, or create another PR. Continue on this branch only.


## 2027-01-02 — Source-derived CBuffer checkpoint and exact-head CI repair

Repository: `Sharnou/Sharnou-Compiler`  
Branch: `stage8c2-selfhost-bootstrap-20261229` (PR #287, OPEN / DRAFT / UNMERGED)  
Base: `stage8c1-selfhost-codegen-pe-20261225` @ `b8c6b2a77fc280ea14ba7ccac4e2cb2421022a17`  
Source checkpoint before this documentation snapshot: `468d0d3fc50bba57fb8e845b04f4d2f5c03d6d22`

### Integrated source/test changes

The branch had advanced beyond the prompt's `666a407c5ff952f215fa1656b38ba06e2c08a7d1` through concurrent commits on the same existing PR. No new branch or PR was created.

- `818469672b07b76b2de80f093fa5eee934607608` corrects the Stage8C2 negative fixture: `@` is a recognized annotation token, so `let value: Integer = 1; @` is rejected during syntax analysis (exit 16), not lexical analysis (exit 15). The exact raw Windows log from the earlier source checkpoint showed Stage0 reporting “Expected '@shader' annotation” and Stage1/Stage3 reporting syntax-analysis failure with exit 16.
- `5a2a11273fdceb959d7d35ade230d4fe22967620` and `468d0d3fc50bba57fb8e845b04f4d2f5c03d6d22` correct the self-hosted CBuffer type-code mapping in `Compiler/ShaderSourceReflection.sharnou`: Sharnou `Integer` / `Int32` map to HLSL `int`, and `UInt32` maps to HLSL `uint`. The fixture already exercises these three types plus `Boolean`. This mapping repair is not yet Windows-qualified.

### CBuffer reflection — partial source-AST implementation

The branch now includes `Compiler/ShaderSourceReflection.sharnou`, called by the Stage3 shader test driver. It tokenizes and parses Sharnou source, runs Sema and the natural struct-layout pass, locates the requested struct AST node, and emits self-describing SHCB v2 field records containing source field names, source-type spans, HLSL-type names, register offsets, field sizes/strides, source-layout offsets/sizes, padding and aligned total size. Stage0 has a source-based `-ReflectCBufferLayout -Source` path, and the Milestone 9B test compares Stage0 JSON with Stage3 binary metadata and hashes.

The implementation is deliberately restricted: it currently accepts a single struct per source file and a scalar 32-bit field subset (`Integer`, `Int32`, `UInt32`, `Boolean`). The current fixture has no arrays, vectors or matrices; fixed-length array counts and 16-byte array strides are therefore not demonstrated. This is partial progress on the source-derived reflection requirement, not full cbuffer layout qualification. The mapping correction above has not yet passed an exact-head run.

### Raw exact-head CI findings and artifact review

At source checkpoint `be16c811d29c15dd7a2c9dc84609722046aa99ed`, three completed Windows Server 2022 workflows failed; the fourth push Stage7A run remained active at the last poll. Raw logs identified:
- Stage8C2 rejected the annotation-position fixture with the stale expected exit code 15 (actual Stage0/Stage1/Stage3 behavior was syntax rejection, exit 16). The test oracle was corrected in `8184696...`.
- Milestone 9A Stage3 native JIT-cache miss created a cache PE whose SHA-256 and size matched the separately emitted Stage3 AOT PE (SHA-256 `07c1d48c95df8611026fa77b8fa7b8a7f47b601c693b4977c1f29a5f0d228937`, 6,144 bytes), but the spawned child exited 1 and produced no `42` output. The positive fixture is `plusOne(41)` and direct AOT output works. The child-launch/runtime root cause remains unresolved; the PE hash match is integrity evidence, not proof of successful execution.
- The Milestone 9B bootstrap gate failed because the Stage8C2 manifest was not PASS after the negative-fixture failure; its log showed Stage2 and Stage3 compiler hashes equal at `A46C17196544D03DCF6D6BBDED066AA07B2975CDE36FE80C05E5D7CA4CBBFD4E`. The compiler-skills report was 4/5 because the Stage0 self-host gate depended on that failing bootstrap manifest.

Downloaded artifacts from that non-final push M6 attempt were inspected: the Milestone 9A PE/cache artifact, Milestone 9B failure artifact, Stage8C2 raw fixture artifact and 4/5 skills artifact. Push-versus-PR uncompressed artifact payload comparison and a complete final-head PE/JIT/cache/shader/WARP audit have not been performed. These old-source artifacts cannot qualify the current candidate.

Four workflows on pre-documentation source checkpoint `468d0d3fc50bba57fb8e845b04f4d2f5c03d6d22` were pending with no job assigned at the last poll:
- Push Stage7A: [53322486630](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/53322486630)
- Push M6 Baseline: [53322486720](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/53322486720)
- PR Stage7A: [53322493261](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/53322493261)
- PR M6 Baseline: [53322493258](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/53322493258)

A later documentation commit has a different HEAD and must receive its own four exact-head runs. No 4/4 success is asserted.

### Remaining Milestone 9B implementation blockers

1. Annotated `@shader` function bodies are not yet traversed into typed SSA `ShaderOperation` records in either Stage0 or Stage3.
2. `ShShaderEmitHlsl` still chooses fixed stage templates, and `ShShaderDecodeSpirvBase64` still decodes fixed proof modules. There is no general record-driven HLSL/DXBC plus SPIR-V 1.3 lowering over arbitrary module/interface/resource/operation records. D3DCompile remains a genuine host compiler for supplied HLSL, not a record lowerer.
3. Source-derived CBuffer reflection is partial as described above; fixed-array/vector/matrix layout and the full requested parity set are not implemented or proven.
4. WARP tests still create a real constant-buffer object only. They do not execute a complete VS+PS render-target draw with exact RGBA staging readback or a CS UAV dispatch with staging-buffer readback.

### Disposition

Milestone 9B: **DEFER / NOT ACCEPTED**. Milestone 9A cache-child execution is also not qualified. PR #287 remains OPEN / DRAFT / UNMERGED. No promotion, merge, release, default-branch update or new PR is authorized.
