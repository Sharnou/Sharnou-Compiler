# Sharnou Compiler and Engine - Accepted Development Plan

**Last maintained:** 2027-01-02 Africa/Cairo
**Repository:** `Sharnou/Sharnou-Compiler`  
**Default branch observed:** `Sharnou-Compiler`  
**Current focus:** Milestone 9B - record-driven Shader IR lowering, source-derived CBuffer reflection, and complete D3D11 WARP execution (DEFER / NOT ACCEPTED)  
**Status source:** `Docs/AI-SESSION-STATE.md`; mandatory process: `AI_START_HERE.md`.

This is the master roadmap/map for the accepted Sharnou direction. A status marked user-reported records the user's Windows validation report, not an independent test executed by the AI.

## 0. Mandatory output qualification gate for every milestone (effective 2026-12-03)

This rule governs every compiler, PE/ABI, decoder, graphics, renderer, Engine, IDE, Honour War, and SharnouDevAgent milestone, including sub-milestones and competing candidate branches.

**No milestone may be selected, preferred over another, recommended as the next milestone, approved, accepted, promoted, or advanced until its actual output has been obtained, inspected, and qualified against explicit acceptance criteria.** This is a hard gate, not a planning preference.

Qualification requires all applicable items below:

1. **Exact identity:** bind the repository, branch, commit SHA, tree SHA, relevant source/test/fixture Git blob IDs and SHA-256 hashes, toolchain/runtime identity, and exact candidate artifact hashes. A branch name, PR title, plan, or prior chat summary is not an identity.
2. **Actual output inspection:** obtain and inspect the real produced output for the milestone. Depending on scope this includes native PE files and their headers/directories/relocations/unwind data, machine code and branch destinations, generated schemas/corpora/reports, actual rendered frames or pixels, runtime state, service/process behavior, or agent checkpoint/restart artifacts. A workflow label or test count is not a substitute for the output itself.
3. **Acceptance mapping:** map every mandatory requirement to a concrete check and observed output. Record expected versus actual behavior, positive/negative/boundary cases, failures, skips, inconclusive results, and unsupported capabilities. Do not silently waive missing checks.
4. **Exact-head execution:** run the required tests on the exact candidate commit and bind each result to workflow/run/attempt/job/step, Windows runner, command, process exit code, and artifact. All mandatory suites must apply to the same candidate head and relevant produced artifacts unless the specification explicitly requires a different independently identified stage.
5. **Artifact integrity and runtime proof:** verify artifact provenance and hashes independently where applicable. Native, graphics, Engine, service, and agent milestones require the runtime behavior specified by their acceptance criteria; static review, source presence, successful compilation, or unrelated regression tests do not establish runtime qualification.
6. **Independent evidence and failure handling:** retain failed attempts and explain the actual defect or infrastructure/tool failure. Distinguish a test failure from a workflow/scheduler failure. A passing subset cannot hide failed, skipped, missing, stale, or inconclusive required checks.
7. **Candidate comparison:** do not rank or choose among competing milestones/candidates until each candidate being compared has passed its own applicable output qualification. Compare only against the same explicit requirements and evidence standard. If any necessary output or evidence is unavailable, leave the decision **UNDECIDED / NOT QUALIFIED**.
8. **Separate authorities:** product-scope authorization, permission to write source, permission to dispatch workflows, technical qualification, owner acceptance, merge, and promotion are distinct states. One never implies another. Do not infer owner approval from silence, a plan, an issue label, a passing workflow, or assistant judgment. Where owner approval is required, request/record it only after the technical qualification evidence is complete.

Until the gate passes, report the milestone as **PROPOSED / NOT SELECTED / NOT QUALIFIED** (or **BLOCKED** with the exact missing evidence). Do not declare a successor milestone or present a preferred candidate. Continue only already-authorized evidence collection or prerequisite work that does not decide the milestone.

Historical statements that a roadmap scope is USER-APPROVED mean only that the user approved the desired product scope. They do not select a particular implementation, qualify its output, approve a candidate branch, or mark any milestone complete. This Section 0 supersedes any older wording that could be read as allowing selection or advancement from a plan, partial CI pass, or uninspected artifact.


## 1. Product objective

Build a self-contained development stack:

1. **Sharnou Language** - a purpose-built language for native engine and game development.
2. **Sharnou Compiler** - bootstrap compiler, native x64 code generator, PE32+ linker/verifier, and eventual self-hosted compiler.
3. **Sharnou Runtime and Standard Library** - memory, strings, files/assets, diagnostics/logging, collections, windowing, event processing, threading, synchronization, and graphics facilities.
4. **Sharnou Engine** - scene/world, geometry, materials, animation, rendering, asset streaming, input, and gameplay services.
5. **Sharnou IDE** - source editing, project management, build diagnostics, asset inspection, profiling, and runtime debugging workflows.
6. **Honour War** - the first complete game built using the Sharnou compiler, IDE, runtime, and Engine.

The long-term target is a high-quality, high-performance third-person 3D MMORPG/ARPG, not merely a compiler demo or a window-clearing sample. The accepted renderer architecture and detailed subsystem roadmap are in [Renderer-Roadmap-3D-MMORPG.md](Renderer-Roadmap-3D-MMORPG.md).

## 2. Non-negotiable toolchain and platform decisions

- Target: AMD64 / x64 Windows, producing native PE32+ executables.
- Bootstrap: Windows PowerShell/.NET, available on Windows; the bootstrap writes machine code and PE structures itself.
- Native compiler and linker: Sharnou-owned implementations. Do not invoke MSVC, Clang, Visual Studio, MSBuild, an external assembler, or an external linker.
- No external compiler, assembler, linker, C runtime, package manager, toolchain downloads, or dependency installation may become a hidden build dependency.
- Use Windows system DLL APIs through verified PE import descriptors and the Windows x64 ABI.
- Preserve 16-byte stack alignment at call sites and the 32-byte Windows x64 caller shadow space. Follow the documented argument registers and stack arguments for Windows APIs.
- Fail closed on unsupported language constructs, unresolved symbols, invalid types, unsupported imports, invalid PE fields, missing runtime prerequisites, ABI uncertainty, or failed verification.
- Never fabricate executables, PE metadata, import libraries, compiler capabilities, runtime output, screenshots, or test results.
- Text source and scripts should remain plain ASCII / UTF-8 without BOM. Validate encoding after generation.
- Asset roles: glTF/GLB for 3D scenes and geometry; KTX2 with Basis Universal and `KHR_texture_basisu` for 3D material textures; AVIF for 2D/UI images.

## 3. Completed milestone history (user-reported Windows acceptance)

These entries record the results explicitly reported by the user. The repository must retain or restore the exact test sources and fixtures needed to repeat the checks; a chat report is not a substitute for checked-in regression evidence.

| Milestone | Delivered scope | User-reported Windows result |
|---|---|---|
| 1 | PowerShell/.NET bootstrap; direct AMD64 PE32+ Hello World; direct KERNEL32 imports; Build/Run/Test shortcuts | Build PASS; Run PASS; exit 0. Hello.exe SHA-256: `6CA5B29FDE63330258C5B4D349C63A27A2D4CB3FA57F07D4375BA6D4F2878F96`. |
| 2 | Lexer, recursive-descent parser, multiple statements, comments, integers/strings, variables/assignment, arithmetic precedence, line/column diagnostics | 18 tests passed, 0 failed; Hello and Arithmetic build/run passed. |
| 3 | Native x64 arithmetic instructions, stack-backed variables, runtime loads/stores/mutation, fail-closed arithmetic runtime errors | 25 tests passed, 0 failed; Hello and Arithmetic runtime output passed. |
| 4 | Sharnou functions (up to four integer parameters), return values, lexical scopes, source-module imports and symbol resolution, expanded PE32+ linker and PE verifier | Six examples passed build, PE verification, and run; Stage 2: 25/25; Stage 4: 20/20; PE verifier: 4/4. |
| 5 | Standard library foundations: memory, strings, files/assets, logging, collections, windowing/events, threading/synchronization; five isolated Engine foundation programs | Engine preflight 5/5; all 12 example/Engine builds passed; Stage 5: 25/25; combined PASS. |
| 6 | Win32 window, DXGI/D3D11 device and swap chain, render-target view, solid-color clear/present loop, frame timing and fail-closed error handling | Engine preflight 5/5; all 12 example/Engine builds passed; Stage 6: 9/9; combined PASS. User confirmed a 60-frame real D3D11 clear/present run. |

### Regression baseline

The cumulative Milestone 6 baseline is **83 cases**:

- Stage 2: 25
- Stage 4: 20
- PE verifier: 4
- Stage 5: 25
- Stage 6: 9
- Total: 83

The user reported all relevant suites passed locally. However, the current repository README explicitly says the imported Milestone 6 branch did not contain the 83-case source suites and fixtures. Therefore the status for the repository-reproducible frozen baseline remains **BLOCKED / RESTORE OR PIN THE EXACT 83-CASE TEST SOURCES** until the actual files are checked in and rerun. Do not claim that this repository has rerun 83 tests until it has.

## 4. Milestone 7 - Self-hosting compiler

**Goal:** a Sharnou-written compiler implementation that can be compiled by the existing bootstrap and then compile itself.

Acceptance sequence:

1. Implement the compiler frontend/backend/linker subset in `.sharnou` source files.
2. Compile that source with the current PowerShell/.NET bootstrap.
3. Produce a genuine native `SharnouCompiler.exe`.
4. Run the native compiler against the same Sharnou compiler source.
5. Produce a second native compiler executable.
6. Compare bootstrap-produced and self-produced artifacts using exact hashes where reproducible, plus structural and behavioral equivalence checks where byte identity is not guaranteed.
7. Run the frozen 83-case regression suite with both compiler stages.
8. Record compiler hashes, source hashes, commands, stdout/stderr, exit codes, and test totals.

Do not describe the compiler as self-hosting until the native compiler has successfully compiled its own source and the verification suite has passed.

### Milestone 7A - Native control flow (current accepted prerequisite)

Required language constructs:

- `if` and `else` statements.
- `while` loops.
- Signed integer comparison operators: `<`, `>`, `<=`, `>=`, `==`, `!=`.
- Nested conditional and loop logic, loop termination, variable mutation, and signed integer edge cases.
- Correct source-location diagnostics and fail-closed rejection of unsupported syntax.

Condition semantics documented on the current branch:

- An integer condition of zero is false.
- Any non-zero integer condition is true.
- Comparisons produce normalized integer results 0 or 1.
- Blocks retain lexical scope; declarations inside if/else/while bodies are not visible outside the body.
- Variables continue to use unique slots allocated within the existing function frame.

Native x64 lowering documented on the current branch:

1. Evaluate the left operand and save it in a temporary stack slot.
2. Evaluate the right operand and move it to `ECX`.
3. Restore the left operand into `EAX`.
4. Emit `CMP EAX,ECX`.
5. Emit the signed `SETcc AL` form (`SETL`, `SETG`, `SETLE`, `SETGE`, `SETE`, or `SETNE`).
6. Emit `MOVZX EAX,AL` to normalize the Boolean value.
7. For if conditions, use `TEST EAX,EAX` and a near `JZ rel32` branch.
8. For if/else, emit a near `JMP rel32` over the else block.
9. For while, place a condition label, branch to loop exit on zero, emit the body, and jump back to the condition label.
10. Resolve branch labels and rel32 displacements in the existing code-fixup pass.

Preserve the existing Windows x64 ABI, caller shadow store, stack alignment, frame pointer, local-slot allocation, function calls, imports, dynamic section layout, base relocations, and PE verifier.

Current documented subset restrictions must remain explicit until deliberately implemented and tested: chained comparisons, string comparisons, logical AND/OR, else-if shorthand, and return nested inside a control-flow block are rejected. Use nested if statements for nested logic.

The branch currently contains a Stage 7A implementation and test runner. The current README identifies eight positive example cases and twelve negative parser/type cases, plus instruction-encoding checks. This does not by itself prove the user's Windows acceptance run; see the session-state and issue register.

## 5. After 7A - planned self-hosting work

The following are ordered work areas, not yet accepted detailed language specifications. Audit the actual compiler source and tests before assigning exact syntax or implementation scope.

- **7B - Compiler-source language gap analysis:** enumerate every construct used by the proposed compiler source; map each to parser, type checker, IR, and x64 backend support; add missing positive/negative tests.
- **7C - Sharnou compiler frontend implementation:** lexer, parser, AST, semantic checks, module loading, diagnostics, and compiler tests written in Sharnou.
- **7D - Sharnou-native backend and linker implementation:** instruction encoding, fixups, PE32+ construction, imports, relocations, and verifier integration written in Sharnou.
- **7E - Bootstrap/native stage comparison:** build native compiler from bootstrap, then compile the same source with the native compiler; compare outputs and behavior.
- **7F - Self-hosting gate:** frozen regression suite, compiler determinism/equivalence, negative tests, ABI checks, PE verification, and recorded reproducibility evidence.

Do not skip 7A or the baseline restoration gate to start a large self-hosting source generation.

## 6. Engine and graphics direction after compiler maturity

The existing Milestone 6 D3D11 clear/present result is only the graphics foundation. It does not mean a complete 3D renderer exists.

The renderer roadmap should be implemented in independently tested layers:

1. Window/device/swap-chain lifetime, resize, device-removed handling, depth-stencil resources, render-target ownership, and deterministic COM release.
2. Vertex/index buffers, input layouts, shader compilation/integration owned by Sharnou, draw calls, transforms, and a visible triangle/primitive.
3. Camera, coordinate system, scene graph/world transforms, material binding, texture and sampler resources.
4. glTF 2.0 / GLB scene and geometry loading; reject unsupported required extensions.
5. KTX2 / Basis Universal texture intake and GPU upload; AVIF for 2D/UI content only.
6. Metallic-roughness PBR, normals, roughness, metallic, AO, and emissive material channels.
7. Directional, point, and spot lighting; cascaded shadow maps.
8. Skeletal animation, skinning, animation blending, terrain/large environments, particles, atmospheric effects.
9. HDR, post-processing, tone mapping, GPU instancing, and LOD.
10. Profiling, stress testing, memory budgets, runtime asset integrity/cache, and Windows visual/performance acceptance.

See [Renderer-Roadmap-3D-MMORPG.md](Renderer-Roadmap-3D-MMORPG.md) for the detailed frame pipeline, ownership model, asset policy, PBR, lighting/shadows, geometry, animation, and definition of done.

## 7. Sharnou IDE and Honour War integration

After compiler self-hosting and Engine APIs are stable:

- Integrate the native Sharnou compiler into Sharnou IDE without hidden external build tools.
- Version the compiler/IDE project and diagnostic interfaces.
- Build the Engine through the native compiler.
- Port the existing Honour War prototype incrementally; do not replace the project with an unrelated fresh starter.
- Preserve the agreed canonical runtime path when integrating the native runtime: `Build\Runtime\SharnouEngine.exe`.
- Maintain the accepted five-source native runtime contract unless explicitly revised.
- Keep game systems, assets, runtime dependencies, and actual native screenshots/tests distinct from static asset manifests or generated mock images.

## 8. Definition of done for every milestone

A milestone is complete only when all applicable evidence exists:

- Accepted source files and documented language/API behavior.
- Positive and negative tests for new features.
- All frozen prior regression tests preserved and rerun.
- Native PE structural verification.
- Actual Windows execution on the target architecture.
- Correct stdout/stderr and process exit codes for console tests.
- Real window/render output and visual evidence for graphics milestones.
- ABI, calling convention, stack alignment, import, relocation, lifetime, and error-path checks.
- SHA-256 hashes for source/build artifacts and an exact test report.
- Updated `Docs/AI-SESSION-STATE.md`, issue register, and AI status issue.

## 9. Planning status

| Work item | State |
|---|---|
| Milestones 1-6 | User-reported Windows PASS; preserve history and exact baseline |
| 83-case frozen repository baseline | Blocked until source suites/fixtures are restored or pinned and replayed on Windows |
| Milestone 7A source implementation | Present on current repository branch; Windows acceptance status not yet confirmed in this session |
| Milestone 7A full regression/ABI verification | Pending |
| Milestone 7B-7F self-hosting | Planned; do not begin until 7A and regression gates are accepted |
| Post-M6 3D renderer | Long-term roadmap; clear/present is not full 3D rendering |
| Sharnou IDE and Honour War integration | Later dependent work |

The latest status, current blockers, issue links, and next action are maintained in [AI-SESSION-STATE.md](AI-SESSION-STATE.md).


## 10. Live GitHub status overlay - 2026-11-20

This section records current branch/PR evidence without changing the accepted milestone scope above.

| Work item | Current evidence | Status / boundary |
|---|---|---|
| Milestone 7A | Default-branch Windows Actions run `44813123428` succeeded at commit `fc015ba925c001e1f647f3897736f6f4bd64f0dc`; suite declares 8 positive, 12 negative, 3 instruction checks | WINDOWS CI PASS; user-local result not separately reported |
| Frozen Milestone 6 regression baseline | PR #6, head `9dfe1bc09685a6f7deb9d29b5192b1aae0686039`, run `44700641397`, 83/83 Windows pass; original package SHA-256 `0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164` | PR open/unmerged; baseline restoration verified on feature branch, default branch still awaits integration |
| Milestone 7B proposal | PR #5, head `0b8dee87b699eabcaaac37f111686231fb29a82c`, run `44693097619`; PR reports Stage 7A 23/23 and Stage 7B 32/32 | Proposed branch only; not user-accepted or merged |
| Native DevAgent utility | PR #7 draft; run `44758761226` succeeded through example build/run, regression tests, DevAgent execution and artifact upload | Native test orchestrator proposal; not an AI source-generating agent; open draft |
| Roadmap/automation extension | PR #4 remains open/unmerged | Documentation and scheduled-workflow proposal; not active on the default branch until merged |

Authoritative live details, blockers, hashes, and next actions are maintained in [AI-SESSION-STATE.md](AI-SESSION-STATE.md) and [AI-ISSUE-REGISTER.md](AI-ISSUE-REGISTER.md). The status tracker is [GitHub Issue #8](https://github.com/Sharnou/Sharnou-Compiler/issues/8).

The connected GitHub toolset cannot create or mutate a GitHub Projects V2 board. The roadmap is therefore a versioned Markdown plan map plus linked GitHub Issues/PRs. Do not misrepresent this as a visual Kanban board.


## User-approved session confirmation - 2026-11-20 22:49 Africa/Cairo

- The user explicitly reconfirmed the Milestone 6 Windows acceptance: Engine foundation preflight 5/5; all 12 examples/Engine builds passed; Stage 6 D3D11 suite 9/9; real window/device/swap-chain/render-target setup and a 60-frame clear/present loop passed; combined result PASS. This remains USER-REPORTED WINDOWS PASS.
- The user accepted the Milestone 7 readiness decision that self-hosting must wait for native control flow.
- The user explicitly accepted Milestone 7A as the next implementation scope: native if/else, while, signed integer comparisons <, >, <=, >=, ==, !=, nested logic, loop termination, runtime variable mutation, signed-edge tests, source-located diagnostics, and fail-closed rejection of unsupported constructs.
- Preserve the existing Windows x64 ABI and stack-frame contract: argument registers, 32-byte shadow space, 16-byte call-site alignment, frame pointer, variable/temporary slot allocation, function-call behavior, and existing PE/import/relocation/verifier behavior.
- Preserve the cumulative M1-M6 regression count of 83. Exact repository reproducibility remains tracked by issue #9; the open PR #6 is not merged into the default branch.
- M7A implementation is documented in the current branch, and Windows Actions run 44813123428 is recorded as WINDOWS CI PASS. A separate user-local M7A test result has not been reported; do not infer one from the M6 report or CI.
- PR #5 proposes 7B Boolean/logical short-circuit, break/continue, and nested returns. That proposal is not accepted scope unless the user explicitly approves it.
- Do not begin the full Sharnou-written self-hosting compiler before the 7A acceptance and frozen 83-case baseline gates are satisfied and the compiler-source language-gap analysis is complete.
- Current default branch HEAD reviewed at session start: f5a12b7c967370bb511a8d4ec6c8a6b9f9afc4b9. Open PRs reviewed: #4 roadmap proposal; #5 unaccepted 7B proposal; #6 frozen 83-case restoration with Windows 83/83 CI evidence but not merged; #7 draft native DevAgent test orchestrator, not an AI source-generating agent.
- Existing enabled task automations were inspected: daily Sharnou DevAgent Progress and weekly Advance Sharnou Stack. Both already include mandatory live-repository read-first instructions and scheduled status persistence. Three legacy Honour War daily-upgrade tasks remain disabled.
- Persistence boundary: GitHub repository files and issue #8 are the canonical session record. Scheduled automations save on their configured runs; there is no per-chat-turn event hook or continuous background monitor. Manually initiated sessions must follow AGENTS.md / AI_START_HERE.md, read the live repository before work, and persist status before ending.
- GitHub Projects V2 board-write operations are not exposed by the connected GitHub tool. The accepted plan map is Docs/AI-DEVELOPMENT-PLAN.md plus the live issue register and linked GitHub issues/PRs; do not claim a visual Kanban board was updated.
- No compiler, test, example, build script, or runtime source was changed in this status-only session. No native build or test was run by the assistant. This session performed repository review and governance/status persistence only.
- Next dependency-ordered actions: (1) review PR #6 and exact baseline provenance/adaptation, then integrate only through the normal review process; (2) capture M7A user-local Windows run evidence separately from CI; (3) re-audit historical ABI risks in issue #1; (4) only after gates, define the 7B+ compiler-source language gap and self-hosting plan.


## Live status overlay - 2026-11-21 08:43 Africa/Cairo

This dated evidence overlay supersedes earlier statements that the 83-case suite is wholly missing. It does not change the accepted Milestone 7A scope or accept Milestone 7B implementation.

- Default branch at the start of this review: `Sharnou-Compiler`, HEAD `8f181ccf533947e41d1ebdfd39a58a02a46667d9`. The latest recorded default-branch Stage 7A run is `44813123428`, success at `fc015ba925c001e1f647f3897736f6f4bd64f0dc`. Six commits after that run changed only the three AI status documents; the current compiler, verifier, Stage 7A test, and workflow blobs are identical to the tested commit.
- PR #6 restores the 83-case Milestone 6 suite on `automation/restore-m6-83-regression`, head `9dfe1bc09685a6f7deb9d29b5192b1aae0686039`. It remains open, unmerged, and mergeable. Windows run `44700641397` passed 83/83; run `44700641419` passed Stage 7A 23/23 on the same PR head. The compiler, verifier, Stage 7A test, and Stage 7A workflow blobs match the default branch. The baseline is therefore reproducibly tested with the current 7A code on the PR branch, but is not yet integrated into the default branch.
- The 83 baseline inventory is Stage 2 25, Stage 4 20, PE verifier 4, Stage 5 25, Stage 6 9. Case-intent classification from the emitted case names is 36 positive and 47 negative; the manifest itself records suite totals, not positive/negative labels. The temporary Stage 2 adapter reclassifies the obsolete pre-7A `if` rejection fixture as a positive case without modifying the hash-pinned original script or fixture.
- Baseline provenance remains partly open: the runner verifies the compressed payload SHA-256 and each restored member against the member hash embedded in the payload. The manifest records the original `SHA256SUMS.txt` digest, but the runner does not re-read that original manifest. The requested file-by-file comparison with the separate R25-R4 archive (SHA-256 `CA01AEACB2E35C6E8039E58F15202A01399DAEA3E0A24E7B4D357772C8EF1274`) is still outstanding.
- PR #5 is an existing isolated 7B candidate, not accepted scope: head `0b8dee87b699eabcaaac37f111686231fb29a82c`, open/unmerged/mergeable, based on the same older base commit. Windows run `44693097619` passed Stage 7A 23/23 and Stage 7B 32/32 (15 positive, 13 negative, 4 instruction checks). It does not run the 83-case baseline. Its test sources are embedded in the PowerShell test file rather than maintained as standalone `.sharnou` examples.
- Static 7A review confirms the signed `CMP EAX,ECX` / `SETcc` / `MOVZX` lowering and the `TEST` / `JZ rel32` / `JMP rel32` label fixups are internally consistent. The 7A test's three machine checks are byte-pattern presence checks, not a decoder that independently validates every branch target; the eight positive runtime cases provide the behavioral check.
- The current ABI audit re-confirms issue #1 risks in source: frames can grow to 1 MiB, the prologue subtracts the frame directly without `__chkstk` or page-touch probing, PE stack commit is 4 KiB, and the linker emits only four sections with no `.pdata` / `.xdata` or populated exception directory. This is static evidence, not a reproduced runtime failure. Keep the ABI gate open before self-hosting.
- PR #7 remains a draft native test orchestrator, not an AI source-generating agent. Windows run `44758761226` built `SharnouDevAgent.exe` (SHA-256 `9F128ED96972858B13C763B4324813B3D6A1970737F2403C10C70717CE947341`), ran it with process exit code 0, and uploaded artifact `14654214120`. The program launches PowerShell regression tests and explicitly prints that the self-hosted native compiler is not implemented; there is no persistent autonomous worker, checkpoint/recovery, host deployment, or restart proof.
- Next dependency-ordered work: user review/integration decision for PR #6; then, only with explicit implementation authorization, base a 7B patch on the restored baseline, add standalone Boolean/loop/return examples and the missing edge tests, and require same-commit Windows evidence for 83 + 23 + 32 = 138 result records. Re-audit/resolve issue #1 ABI gaps before claiming self-hosting readiness.


## 8. Autonomous SharnouDevAgent track - requested architecture, not yet implemented

The user has requested a native autonomous development agent with local search/read/download/knowledge ingestion, reasoning and task planning, specialist agent creation/editing, compiler/Engine repair with automatic test-backed corrections, authorized static reverse engineering, and optional second-opinion integrations with OpenAI and Perplexity. The durable architecture and acceptance gates are in [SHARNOU-DEVAGENT-AUTONOMOUS-ARCHITECTURE.md](SHARNOU-DEVAGENT-AUTONOMOUS-ARCHITECTURE.md); tracking issue [#14](https://github.com/Sharnou/Sharnou-Compiler/issues/14).

This is a separate requested product track, not a declaration that an AI agent exists. PR #7 is only a native test orchestrator and remains an open draft; the default-branch compiler has no model-safe process broker. The current PR #7 prototype's raw command string + indefinite wait must not be exposed to model-generated commands. The primary mode must be a Sharnou-owned in-process local model runtime that works offline. OpenAI Responses and Perplexity Agent API adapters are optional only. Tool calls must be typed and permission-scoped, and source repairs must use staging transactions, regression gates, and rollback.

Dependency order: restore/pin the exact 83-case baseline and retain the ABI gates; then build a restricted process broker; then native search/read/download/quarantine and persistent evidence memory; then local model inference; then planner/subagents and validated agent manifests; then bounded self-correction and static reverse engineering; finally optional provider adapters. The default 7A/compiler scope and the self-hosting prerequisite are not bypassed by this parallel DevAgent track.

Current status: ARCHITECTURE RECORDED; IMPLEMENTATION NOT STARTED; LOCAL INFERENCE NOT BUILT; AUTONOMOUS REPAIR NOT RUN. Acceptance requires offline operation without AI provider credentials, durable restart recovery, process isolation and timeouts, source-hash/evidence journals, passing security/rollback tests, and Windows runtime evidence.


## 11. User-approved advanced bug research and escalation - 2026-11-27

The user has made advanced bug-resolution research a required SharnouDevAgent capability. This extends the autonomous-agent scope; it does not mean the capability is already implemented.

Required workflow for a hard defect:
1. Reproduce the failure and persist the exact source commit, compiler/runtime identity, Windows environment, error/exit code, relevant logs, expected/actual behavior, and a minimal failing test or reduced fixture.
2. Search local source/history/tests and current official documentation, specifications, and upstream issue trackers. Use bounded HTTPS research with source-host policy, redirect/response limits, timestamps, provenance, and citations.
3. When local diagnosis remains unresolved, consult configurable OpenAI and Perplexity developer APIs independently or comparatively. OpenAI integration should use the official Responses API and web-search tool where appropriate. Perplexity integration should use its current documented Agent API and/or Search API. Verify current endpoints, authentication, request/response schemas, models, quotas, and pricing from official documentation during implementation.
4. Do not automate consumer ChatGPT/Perplexity browser sessions, store account passwords/cookies, scrape private sessions, bypass access controls, or treat a ChatGPT subscription as API credentials. Use official developer APIs or approved public search endpoints.
5. Redact secrets, personal data, machine identifiers, private paths, unrelated proprietary source, and credentials before external submission. Keep provider keys outside source control in the protected Windows credential boundary. Enforce opt-in and minimum-context disclosure for private source.
6. Treat web results, provider diagnoses, and generated patches as untrusted evidence. Verify claims against primary sources and local reproduction. Model output cannot grant permissions or execute tools directly; all actions pass the existing typed tool broker and policy engine.
7. Require two independent evidence paths for security-sensitive or high-impact bugs. Record disagreements, confidence, assumptions, unresolved questions, citations, and retrieval timestamps.
8. Enforce per-provider timeouts, retries/backoff, rate-limit handling, cache freshness, request/token/cost budgets, host allow/deny lists, citation checks, and safe fallback when a provider is unavailable.
9. Implement credential-free mock contract tests and live-provider tests only when valid credentials are explicitly provisioned. Acceptance must cover provider 401/timeout/rate-limit/malformed response, adversarial instructions, redaction, provider disagreement, stale/missing sources, budget exhaustion, and an end-to-end reproduced-failure -> research -> minimal patch -> regression -> Windows verification -> pull-request workflow.

Provider consultation is an escalation channel, not a prerequisite for every task. Sharnou must continue safe local/offline work when providers are unavailable. The compiler generates the agent executable; configured AI services provide model reasoning. Neither should be described as the other.

Implementation dependency: complete the safe native runtime transport/JSON/secret boundary, durable task/evidence journal, typed broker, isolated patch workflow, and Windows verification gates before enabling model-facing source modification. This research capability is REQUIRED in the final autonomous agent definition of done, but remains NOT IMPLEMENTED until code, tests, provider contracts, and end-to-end evidence exist.

## 12. User-approved compiler and Engine delivery scope - 2026-11-27

The user has explicitly confirmed the following milestones as required delivery scope. This supersedes earlier historical notes that described 7B as unaccepted scope. This is approval of the deliverables, not approval of any existing PR, not acceptance of its code, and not evidence that a milestone is complete.

### Compiler language and native ABI gates

- **7B:** Boolean semantics; logical operators with runtime short-circuit behavior; break; continue; nested returns. Tests must include dynamic-variable-left AND/OR skip and evaluate paths, nested loop target behavior, Boolean ABI rejection until supported, and verified branch destinations.
- **7C:** Primitive types, structs, pointers, arrays, slices, and explicit memory ownership/lifetime rules, with positive, negative, boundary, and verifier tests.
- **7D:** Typed intermediate representation and a verifier that rejects malformed or invalid IR before code generation.
- **7E:** Windows x64 ABI correctness, PE hardening, unwind metadata, and stack probing, with runtime and independent-verifier evidence.

The old PR #5 remains only a candidate implementation: it is open/unmerged, stale against the current default branch, and its 32-case 7B suite does not run the frozen 83-case baseline or the additional dynamic-left/branch-target tests. Do not merge or copy it automatically. The accepted 7B scope must be implemented or reconciled on a fresh isolated branch after the baseline and ABI dependencies are verified. Require the frozen 83-case suite, current Stage 7A suite, and expanded 7B suite on the same exact Windows-tested commit before calling 7B accepted.

### Engine and Honour War acceptance gates

- **8 / D3D11 geometry:** Native vertex and index buffers and actual indexed-triangle pixels rendered by the real Sharnou Engine executable.
- **9:** Runtime shaders, depth buffer, camera, and 3D transformation pipeline.
- **10:** Runtime textures, PBR materials, lighting, and shadows.
- **11:** glTF/GLB scene and model loading, KTX2 material textures using KHR_texture_basisu, and skeletal animation.
- **12:** Terrain, particles, atmosphere, and measured rendering optimization.
- **13:** Integrated MMORPG camera, characters, combat systems, and world rendering in Honour War.

These are user-approved required outcomes, not currently completed milestones. Source scaffolding, headers, clear/present-only tests, policy checks, and roadmap documents do not satisfy the runtime acceptance criteria. Preserve the runtime asset roles already defined in this plan: glTF/GLB for 3D scenes/models, KTX2 with KHR_texture_basisu for 3D material textures, and AVIF for 2D/UI raster visuals.

### Autonomous Sharnou AI Development Agent

The Sharnou-compiled persistent AI development agent and the advanced bug-research/escalation capability in sections 8 and 11 are also approved required product scope. The final agent must be compiled from Sharnou-language source to a genuine native Windows x64 executable, operate on a configured persistent host, recover durable work after restart, use constrained repository tools, and create evidence-backed pull requests. It must support public Internet research and optional OpenAI and Perplexity developer-API consultations for difficult bugs, with secret redaction, bounded budgets, independent verification, and the same policy gates as local actions.

### Current disposition

- Scope: **USER-APPROVED** for 7B-7E and 8-13, plus the autonomous AI agent and research escalation.
- Implementation: **PENDING**; no milestone is marked complete by this approval.
- Existing PRs: remain open/unmerged unless separately reviewed; this automation must not merge them.
- Dependency order: verify and integrate the frozen M1-M6 baseline/provenance and ABI gates; complete 7B-7E; implement the native runtime and safe process/research interfaces; generate and validate the Sharnou-compiled agent; then complete Engine geometry through world-rendering milestones and integrate Honour War when its prerequisites pass.


## Phase 2B.8 R5.1 qualification status - 2026-11-28

R5.1.a and R5.1.b have passed their bounded exact-head Windows qualification on stacked draft feature branches; neither is integrated into the default branch and neither establishes a running SCM authority service.

- **R5.1.a relocation primitive:** PR #33, exact head `2583faec76d5e469962756d17d2ffabecd6fcd98`; Windows run [46066382172](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46066382172) SUCCESS; relocation suite 21/21, Stage 7A 24/24, frozen M1-M6 83/83, combined PASS. Evidence artifact 15231785189, SHA-256 `698ebd55dfb66b529cd8b001aa986e4832e995e8f37a68f7906c7db19546b725`.
- **R5.1.b typed callback pointers/Win64 ABI:** PR #35, exact head `ab00219f1aa9783c148035b754eebce7269f6fbb`; Windows run [46070065850](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46070065850) SUCCESS; focused callback ABI probe PASS, Stage 7A 24/24, frozen M1-M6 83/83, exact-head manifest PASS. Evidence artifact 15232513039, SHA-256 `b246b9e588d06c956ce59ea6583b7da99f1d9a02f3e35df50e8a5fc9a99ed10f`.
- The R5.1.b manifest states `native_scm_service_implemented=false`. The callback intrinsic remains test-only and opt-in; no native SCM service executable has been generated or run.
- **Next required implementation:** R5.1.c, a genuine inert SCM service image compiled from Sharnou source. It must use exact typed callback signatures, bounded lifecycle state, a verified final PE import table/relocation/exception directory, and disposable Windows SCM installation/start/stop tests. No pipe, key, journal, profile mutation, or child execution belongs in R5.1.c.
- **Next qualification:** R5.1.d must test actual SCM start, SERVICE_RUNNING, STOP/SHUTDOWN/INTERROGATE, STOP_PENDING/STOPPED, initialization failure injection, repeated stop/start, forced termination, process exit, and handle cleanup. R5.2 service SID/CNG key implementation must wait until R5.1.c and R5.1.d pass; R5.3 transport must wait until R5.2 passes.
- PR #36 records R5.2/R5.3 design only and does not waive R5.1.c/.d. The Low-IL AppContainer DPAPI subtest remains INCONCLUSIVE because the Windows PowerShell runner could not load `System.Security`; it is not accepted evidence.

This status overlay changes no milestone scope and does not approve merging any PR, installing a persistent service, enabling model-facing execution, or deploying an autonomous agent. Model-facing and autonomous execution remain DISABLED; Phase 2B.8 remains NOT SECURITY ACCEPTED.


## Milestone 9A — 11-module bootstrap and native JIT status (2026-12-31)

The Stage1 → Stage2 failure on the 11-module closure has a source-level capacity diagnosis: the compiler bundle has 269 declared functions, while the self-hosted backend's old `functionOffsets` array held 512 Int64 slots and required two slots per function (256-function practical limit). The branch correction enlarges it to 640 slots for the shared 320-function backend limit and adds a checked two-slot index guard. Stage0's growable runtime-function list explicitly bounds declared functions to 319 plus the synthetic entry. A 257-function regression fixture is wired into Stage8C2 tests. **This correction is awaiting Windows runtime proof and Stage2/Stage3 fixed-point requalification.**

Five executable compiler-skill specifications and `Tools/Invoke-CompilerSkills.ps1` are present and wired to `Test.ps1` and both Windows Server 2022 workflows. Their 5/5 runtime gate is awaiting exact-head execution.

**Blocking requirement:** Stage3 native `--emit-mode=jit` and content-addressed `--emit-mode=jit-cache --cache-dir` are not implemented. `Compiler/JitRuntime.sharnou` remains fail-closed (error 901 / exit 22); the Stage0 host JIT/cache is not Stage3 self-hosted execution. The requested Win64 native memory/symbol/unwind APIs and direct entry invocation are unimplemented/unqualified. Milestone 9A remains **DEFER / NOT ACCEPTED** until native Stage3 JIT/JIT-cache, AOT/JIT test coverage, 11-module fixed point, skills 5/5 and four exact-head Windows Server 2022 workflows plus artifact audit pass. PR #287 remains OPEN / DRAFT / UNMERGED.

## Stage3 JIT-cache fail-closed test status (2026-12-31)

Commit `dc135934598b346ca72b3d717a2e4485d123ab2b` adds an explicit Stage3 `--emit-mode=jit-cache --cache-dir` negative test to Milestone 9A. It requires a non-zero rejection and an empty isolated cache directory while recording JIT-cache as DEFER. This prevents a silent AOT fallback from being mistaken for cache operation. Positive Stage3 cache miss/hit is not implemented; this does not change Milestone 9A's DEFER / NOT ACCEPTED disposition.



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


## Stage 8C-2 semantic/ABI and compiler-pass repair — 2027-01-01

**Disposition: IN PROGRESS / DEFER / NOT ACCEPTED.** This section records source corrections on PR #287 only. It does not qualify the 11-module fixed point, Stage3 JIT/JIT-cache, or any milestone.

### Stage1 -> Stage2 semantic rejection

The exact bundle from Windows run `53004086158` was independently downloaded and inspected:
- Bundle SHA-256: `e650c38248c27e44b1c9d664adca9e930719eefac478a05353ffca67367c1249`
- Bundle size: 512,223 bytes; 11 modules.
- The first relevant UInt64 cast is `VirtualFree(base,0 as UInt64,32768 as UInt32)` in `Compiler/JitRuntime.sharnou`; the cast begins at bundle byte offset `484367`.
- `Stage8BSemaNumeric` previously accepted semantic type codes 3..11, while `UInt64` is code 12. The cast node therefore failed the Sema numeric-cast predicate (error 49 by source control flow). The original run predates failure-only semantic diagnostics, so that exact error code was inferred from the source path, not claimed as a captured CI diagnostic.
- The Win64 Sema ABI table also used signed Int64/Int32 codes for Win64 SIZE_T/DWORD parameters. It now uses UInt64/UInt32 codes, including VirtualAlloc/VirtualProtect/VirtualFree/FlushInstructionCache/RtlMoveMemory, RtlAddFunctionTable, CreateProcessA, GetExitCodeProcess, GetStdHandle and WaitForSingleObject. Pointer parameters remain pointer-typed; no ownership or pointer invariant was weakened.
- UInt64 semantic width/alignment and the complete primitive-width mapping were corrected: Byte/UInt8 are 1 byte, Int16/UInt16 2, Int32/UInt32 4, and Integer/Int64/UInt64 8. The IR verifier retains its separate IR type-code domain.

### Additional Stage0/Stage1 integration corrections

- Stage0's builtin registry now exposes the five process APIs already described by its Win64 ABI/import specifications: CreateProcessA, GetExitCodeProcess, GetStdHandle, WaitForSingleObject and CloseHandle.
- Stage1 cache-child startup uses UInt8 buffers at Ptr<UInt8> Win64 boundaries; Byte CLI path bytes are explicitly converted. GetExitCodeProcess writes to a scalar UInt32 local because the Stage0 allocator supports Byte[], UInt8[] and Int64[] arrays, not UInt32[].
- The Stage8C2 RtlAddFunctionTable test oracle was corrected: EntryCount is DWORD/UInt32 (Sema type code 10), not signed Int32 (code 9); BaseAddress remains Ptr<UInt8>.

### Compiler pass boundaries and headless contract

Stage1's enforced order is Lexer (`Stage8LexerTokenize`) -> Parser (`Stage8ParserParse`) -> Ownership/Sema (`Stage8BSemaCheck`) -> Typed-IR lowering -> `Stage9AVerifyTypedIR` -> x64 codegen -> PE/JIT linker. The pass inputs/outputs are source, tokens, AST, semantic result, verified typed IR and executable artifacts; compiler passes must not depend on editor, viewport, window, or GUI state.

Stage0's host order is module loading/lexing -> `Parse-Module` -> `ConvertTo-SharnouIR` -> `Verify-SharnouIR` -> `Verify-TypedIR` -> `Resolve-ModuleImports` -> PE unwind/import emission. **Known architectural difference:** Stage0 currently performs some type/scope/ownership checks while constructing the parsed AST; its post-parse IR verifiers are explicit, but the legacy host has not yet been refactored into a wholly separate AST Sema pass. Do not describe that separation as complete. `Tools/Invoke-CompilerSkills.ps1` now guards pass ordering and rejects GUI/windowing calls or editor/view state in compiler-pass modules; this static guard is not a substitute for runtime qualification.

### Qualification gate

The pre-documentation candidate's four Windows Server 2022 workflows are not final-head evidence. The final documentation-bearing HEAD must independently complete all four exact-head lanes with SUCCESS and zero failed steps, and the PE/JIT/cache/bootstrap artifacts must be downloaded and independently audited. Stage3 native `--emit-mode=jit` and `--emit-mode=jit-cache --cache-dir` are implemented in the current source: `Stage9AJitExecuteNative` performs in-memory PE mapping, import binding, relocation, dynamic unwind registration, protection transitions, instruction-cache flush and `sh_jit_invoke`; the cache path computes source/compiler/target identity, validates PE+manifest, reports CACHE_MISS/CACHE_HIT, launches the cached PE with inherited stdio, and rejects tampering. `Tests/Test-Milestone9A.ps1` contains positive/negative JIT, cache miss/hit/tamper, and standalone Game AOT checks. These implementations remain NOT QUALIFIED until all tests pass on the final exact HEAD and their raw artifacts are independently audited. Keep PR #287 OPEN / DRAFT / UNMERGED; do not accept or promote this milestone.


### Final source delta before documentation snapshot — 2027-01-01

The Stage1 cache-directory creation path was also brought onto the exact Win64 ABI: it copies the CLI Byte slice into a null-terminated UInt8 buffer before calling CreateDirectoryA, matching Ptr<UInt8>. The compiler-skills guard now uses the last execution-site occurrence for Stage0 verifier/import/emitter calls (rather than matching earlier helper declarations); static inspection confirms monotonic Stage0/Stage1 pass positions and no GUI/windowing call or editor-state token in the 11 compiler pass modules. Stage0 contains target-game UI code emitters, which are backend code generation for game executables, not compiler editor/UI state.

The final source candidate before this documentation snapshot is `fadb1783b430aaa3f65f6a3becaf97aa0faf9bb7`. Four pre-documentation exact-head workflows for that candidate are pending; they do not qualify the final documentation-bearing HEAD. After this snapshot commit, run all four Windows Server 2022 workflows again on the resulting exact HEAD and audit their raw artifacts. Keep disposition DEFER / NOT ACCEPTED until that final evidence is complete.
 
## Milestone 9B — Shader compilation and GPU pipeline integration (2027-01-02)

Target branch: stage8c2-selfhost-bootstrap-20261229 (PR #287, OPEN / DRAFT). The candidate adds Compiler/ShaderCompiler.sharnou as the twelfth module and Stage0 host support for D3DCompile/DXBC, DXC availability probing, SPIR-V 1.3 proof streams, HLSL cbuffer layout reflection and D3D11 WARP constant-buffer allocation. Tests/Test-Milestone9B.ps1 is wired through Test.ps1 and the push/pull_request Windows Server 2022 workflows. The HLSL vertex, pixel and compute proof templates were aligned with their corresponding SPIR-V example semantics and strengthened SPIR-V checks now inspect stage execution models, selected instructions and key interface/resource/block/offset decorations. PowerShell 7 Reflection.Emit assembly creation was corrected to use AssemblyBuilder.DefineDynamicAssembly.

### Current delivery boundary

The current HLSL and SPIR-V emitters are still canonical stage templates, not general record-driven lowerers. ShaderModule and related typed records and validation routines exist, but arbitrary shader input/output semantics, operations, CBuffer declarations and resource bindings are not yet consumed by the emitters. Inline shader syntax is not yet part of the Sharnou language frontend. Stage3 CBuffer binary metadata still lacks actual field-name/type strings; the test reader supplies fixed names, so Stage0/Stage3 full metadata parity is incomplete. Stage0 reflection is driven by a JSON layout description and has not yet been tied to arbitrary compiler struct declarations. WARP testing covers constant-buffer allocation, not a complete vertex/pixel/compute execution pipeline.

### Remaining implementation and qualification sequence

1. Connect parsed ShaderModule, ShaderStage, input/output semantics, CBuffer declarations, resource bindings and typed operations to a shared validated IR consumed by both HLSL and SPIR-V emitters. Reject unsupported operations with structured diagnostics.
2. Replace fixed SPIR-V templates with an instruction builder that allocates IDs, tracks bounds, writes OpName/OpMemberName, type/constant/function instructions and valid stage execution modes, then validates module structure and semantic bindings. Keep the output deterministic and dependency-free.
3. Make CBuffer reflection source-driven from Sharnou struct/type declarations and emit the same field names, type names, array counts, offsets, sizes, explicit padding ranges and aligned total from Stage0 and Stage3.
4. Keep D3DCompile as the authentic DXBC producer and audit its container/chunk outputs. Use Microsoft DXC only when both dxc.exe and dxcompiler.dll are discoverable; otherwise record explicit DXC_UNAVAILABLE. Never synthesize DXIL.
5. Extend D3D11 WARP coverage beyond constant-buffer creation when pipeline execution is introduced; keep resource/device ownership and cleanup checks explicit.
6. Requalify the final documentation-bearing HEAD through push M6, push Stage7A, PR M6 and PR Stage7A Windows Server 2022 workflows. Require 4/4 success, zero failed steps and no stale-head substitution. Download every relevant artifact and audit raw logs, PE/import/module closure, Stage2/Stage3 SHA equality, JIT/JIT-cache miss/hit/tamper rejection, standalone AOT, shader containers, SPIR-V and WARP records.
7. Keep PR #287 open/draft for owner review. Do not close the milestone until the actual outputs satisfy these gates.

### Qualification disposition

DEFER / NOT ACCEPTED. Source implementation presence, a twelve-module declaration, pending Actions runs or a green aggregate alone do not establish milestone acceptance. The earlier 1a552dfe logs exposed a Stage0 fixture grammar error for a bare sh_process_exit statement and a PowerShell automatic $Args parameter collision; both were repaired on the PR branch. Final-head Windows evidence remains mandatory.


## PR #287 Milestone 9B engineering checkpoint — 2027-01-02

Repository: `Sharnou/Sharnou-Compiler`  
Branch: `stage8c2-selfhost-bootstrap-20261229`  
PR: #287, OPEN / DRAFT / UNMERGED  
Base: `stage8c1-selfhost-codegen-pe-20261225` @ `b8c6b2a77fc280ea14ba7ccac4e2cb2421022a17`  
Prepared source commit incorporated: `5119c9760f276e334296f1b9eb69b12ceb1b8696`  
Stage8A test correction: `4bfdf60f26a71d075e8d02740ed8c540d474efd1`

### Work actually incorporated

- Fast-forwarded the existing PR branch to the user's prepared commit `5119c9760f276e334296f1b9eb69b12ceb1b8696`; no new branch or PR was created.
- That commit repairs Milestone 9A unwind semantic-fingerprint comparison, adds the `@` lexer token and `@shader(stage = ..., entry = "...")` AST/parser/Sema support, skips annotation nodes during normal full-IR lowering, adds typed SSA record validation/append helpers, and corrects Byte casts in the Milestone 9B driver.
- The prepared-commit workflow exposed a stale Stage8A negative fixture: `@` had become a valid annotation token, while the test still expected a lexical rejection for `let x = @;`. Commit `4bfdf60f26a71d075e8d02740ed8c540d474efd1` updates the Stage0 token-kind reference map and expects the invalid expression context to be rejected by the parser. This is a test-oracle correction; exact-head Windows confirmation is required.

### Required engineering pieces still NOT IMPLEMENTED

1. **AST to typed SSA shader lowering:** annotations are parsed and semantically matched to function names, but function-body AST nodes are not traversed into `ShaderOperation` records. The test driver manually appends SSA records; that is not AST-derived lowering.
2. **General record-driven HLSL/DXBC and SPIR-V:** `ShShaderEmitHlsl` still emits fixed vertex/pixel/compute strings. `ShShaderDecodeSpirvBase64` still selects embedded canonical Base64 modules. Existing record validators are not consumed by a general code generator. Stage0's `Compile-ShaderModule` can compile supplied HLSL with real `d3dcompiler_47.dll!D3DCompile`, validate DXBC, and probe genuine DXC availability; this host capability does not make the self-hosted record emitters general-purpose. Never synthesize DXBC or DXIL.
3. **Source-derived Stage0/Stage3 CBuffer reflection:** `ShShaderReflectCBuffer` calculates layout from supplied type-code/array-count arrays, and Stage0 `Reflect-CBufferLayout` accepts JSON field descriptions. The test still supplies fixed field names/types and expected offsets. Actual struct AST/IR field names, source types, HLSL types, arrays, padding and aligned size are not emitted identically by both compilers.
4. **Full three-stage D3D11 WARP execution:** current WARP coverage allocates a real constant-buffer object only. No complete VS+PS input-layout/vertex-buffer/render-target/staging-readback pipeline or CS shader/UAV dispatch/readback is proven.

### Exact-head CI handling

The four Windows Server 2022 lanes triggered for prepared commit `5119c9760f276e334296f1b9eb69b12ceb1b8696` checked out that exact SHA. The Stage7A push and PR combined `Test.ps1` steps and their independent Stage8A checks reported failure; Stage7D and Stage7E independent steps passed in those lanes. The PR M6 lane also reported Stage8A failure after Stage7A-7E passed; Stage8B was skipped, while Stage8C-1 continued under its `if: always()` condition and remained active at the last poll. The Stage8A negative-fixture mismatch was corrected in `4bfdf60f26a71d075e8d02740ed8c540d474efd1`. Workflow runs on `4bfdf60f26a71d075e8d02740ed8c540d474efd1` were queued/pending at the last pre-documentation poll. None of these stale/pre-documentation heads can qualify the final documentation-bearing HEAD.

The final documentation-bearing HEAD must have all four exact-head Windows Server 2022 workflows complete with SUCCESS and zero failed steps. Inspect each step, preserve failed attempts, download and independently audit raw artifacts, verify Stage2Compiler.exe and Stage3Compiler.exe SHA-256 equality, verify all five compiler skills, and compare uncompressed push/PR artifact payloads. A green aggregate alone is insufficient.

### Disposition and next engineering boundary

Milestone 9B remains **DEFER / NOT ACCEPTED**. The four items above are blocking implementation gates; parser acceptance, manually-created SSA records, fixed proof templates, JSON cbuffer input, constant-buffer allocation, or source presence do not satisfy them. Continue only on this existing branch/PR. Keep PR #287 OPEN / DRAFT / UNMERGED for owner review. No acceptance, merge, release, default-branch promotion, or new PR is authorized by this checkpoint.


## 2027-01-02 — PR #287 Milestone 9B current source checkpoint

Source checkpoint before this documentation snapshot: `468d0d3fc50bba57fb8e845b04f4d2f5c03d6d22`. PR #287 remains OPEN / DRAFT / UNMERGED on `stage8c2-selfhost-bootstrap-20261229`; the base remains `b8c6b2a77fc280ea14ba7ccac4e2cb2421022a17`.

### Implemented partial work

- Corrected the Stage8C2 negative annotation-position fixture to expect syntax rejection (exit 16), as observed in the earlier raw Windows log.
- Added the source-AST Stage0/Stage3 CBuffer reflection path via `Compiler/ShaderSourceReflection.sharnou`. It parses the Sharnou source, runs Sema and natural source layout, serializes source field names and type strings, HLSL types, field offsets/sizes, padding and aligned total. The current fixture tests `Integer`, `Int32`, `UInt32` and `Boolean`; the self-hosted source type mapping was corrected so signed 32-bit maps to HLSL `int` and unsigned 32-bit maps to `uint`.
- The reflection implementation remains scalar-32-bit only and single-struct-per-file. Fixed-size array counts and 16-byte HLSL array strides, float/vector/matrix field types and broader nested-struct support are not yet implemented or verified. The current field set does not prove every reflection requirement.

### Remaining implementation plan

1. **AST to ShaderOperation lowering.** Add a stage-aware AST walker for each annotated function. Resolve parameters, declared interfaces, CBuffer loads and resource references into typed values; lower supported expressions to validated SSA IDs; lower return/output and storage writes to StoreOutput/StoreUAV. Run the same fixture through Stage0 and Stage3 and compare normalized operation records. The existing manually appended records are only a validator test and must not be called AST lowering.
2. **General record-driven HLSL.** Replace stage-string selection with a module emitter consuming input/output semantic records, cbuffer declarations and field layouts, resources/samplers and the typed SSA operation stream. Generate deterministic entry-point signatures and reject unresolved or unsupported types.
3. **General SPIR-V 1.3.** Replace Base64 selection with a bounded word builder over the same IR; allocate monotonically increasing IDs, emit all required capabilities/memory/entry-point/name/type/constant/variable/decorate/function and typed operation instructions, and validate instruction word counts, bounds, IDs, stage models, decorations and operation semantics. The result must be the same module graph as the HLSL source lowering, not an unrelated fixed shader.
4. **Source-derived constant-buffer layout.** Extend the actual source type system and both reflection paths for all accepted cbuffer scalar/vector/matrix/fixed-array forms. Define fixed-array syntax or use an already-supported static array form; do not mistake dynamic `T[]` descriptors for fixed cbuffer arrays. Compute 16-byte array strides, aggregate/register packing, source layout, explicit internal and trailing padding and aligned size. Tests must derive names/types/offsets from AST, not hard-code fixture field metadata.
5. **D3D11 WARP execution.** Add COM vtable contracts and ownership tests for vertex/pixel shader objects, input layout, vertex buffer, constant buffer, RGBA8 render target, draw, copy to staging and exact pixel readback. Add compute shader, CB, UAV buffer, Dispatch(1,1,1), staging copy and exact result readback. Keep device/context/resource Release balanced on all error paths.
6. **Stage3 JIT-cache regression.** The earlier exact-source run produced a cached PE byte-identical to Stage3 AOT but the child process exited 1 without the expected `42` output. Keep this as a separate blocker; capture child process/standard-handle/WriteFile diagnostics and repair the actual runtime issue rather than changing the expected output or weakening the test.
7. **Requalification and artifact audit.** Run all four final-doc-head Windows Server 2022 workflows; require SUCCESS and zero failed steps. Inspect exact job steps/raw logs. Download and independently audit PE, import table, Stage2/Stage3 bootstrap closure, native JIT/JIT-cache miss/hit/tamper, DXBC/DXIL, SPIR-V, CBuffer and WARP artifacts. Confirm Stage2Compiler.exe and Stage3Compiler.exe SHA-256 equality, compiler skills 5/5, and equal uncompressed push/PR artifact payloads. Pending or stale-head runs are not qualification.

### Latest pre-documentation workflow state

The four runs for `468d0d3fc50bba57fb8e845b04f4d2f5c03d6d22` were pending with no job assigned at last poll: push Stage7A `53322486630`, push M6 `53322486720`, PR Stage7A `53322493261`, PR M6 `53322493258`. A documentation-bearing commit has a different head and requires four new exact-head workflows. No 4/4 success is claimed.

Disposition: **DEFER / NOT ACCEPTED**. Preserve PR #287 OPEN / DRAFT / UNMERGED.
