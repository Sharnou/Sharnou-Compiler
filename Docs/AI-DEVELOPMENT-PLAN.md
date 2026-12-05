# Sharnou Compiler and Engine - Accepted Development Plan

**Last maintained:** 2026-12-05 Africa/Cairo
**Repository:** `Sharnou/Sharnou-Compiler`  
**Default branch observed:** `Sharnou-Compiler`  
**Current focus:** E.3.6.4-EXPORTED-1 through EXPORTED-5 are qualified on exact-head Windows evidence, bounded to synthetic DLL/export/span probes. R2.6 170/170; R2.7.1-R2.7.10 158/158; Stage 7A 23/23; encoding 143/143; exact binding 124 files. DLL profile 26/26; host/span/guard page 33/33; internal String ABI 11/11; EXE compatibility PASS. A 7,168-byte Sharnou PE32+ DLL with 13 exports was built, loaded and invoked. Decoder A/B, normative corpus and DPRB remain open; overall Reverse Engineering is INCOMPLETE.
**Status source:** `Docs/AI-SESSION-STATE.md`; mandatory process: `AI_START_HERE.md`.


> **Source-strategy decision — 2026-12-04:** The user directed that Intel and AMD must not be contacted for permission. The previously planned E.3.6.3-A official vendor-manual provenance/request path and all Intel/AMD request drafts are superseded for execution; drafts are archived and marked DO NOT SEND. Follow [E.3.6.5.6 — AMD / ROCm GitHub No-Contact Source Pivot](H4.0-E.3.6.5.6-AMD-ROCm-GitHub-Only-Source-Pivot.md) and the [E.3.6.5 authority milestone tracker](H4.0-E.3.6.5-Authority-Reentry-Next-Milestones.md). Work may proceed on individually license-verified GitHub implementation sources, CPUID/processor profiles, licensed decoder differential testing, and a separately namespaced AMDGPU/GFX branch. These sources do **not** automatically establish normative x86/AMD64 architecture truth. Do not call an implementation-differential dataset a normative corpus, do not freeze E.3.6.7 from implementation consensus, and do not authorize existing Decoder A/B under the normative milestone contract. E.3.6.7 remains 0 / NOT_FROZEN; the full Reverse Engineering system remains INCOMPLETE.

This is the master roadmap/map for the accepted Sharnou direction. A status marked user-reported records the user's Windows validation report, not an independent test executed by the AI.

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


## 13. H.4.0-E.3.6 — Independent AMD64 reverse-engineering and decoder qualification

The H.4.0-E.3.6 track continues the binary-level reverse-engineering scope from Issues #125 and #126. Keep current-H4 binary evidence distinct from historical M1-M6/Fix1 outputs.

### E.3.6.1 — Decoder source provenance and build feasibility

- Pinned and inventoried iced-x86 v1.21.0, Zydis v4.1.1 and the exact Zycore v1.5.2 submodule. The canonical recursive tree-inventory SHA-256 values and selected source-file hashes are in the E.3.6.1 qualification package.
- Disposition: **SOURCE PROVENANCE PARTIAL PASS / BUILD AND DECODER QUALIFICATION BLOCKED**. No decoder adapters were built or executed. The pinned source commits were unsigned according to GitHub's verification metadata. Canonical tree digests are not raw archive hashes.
- Preserve all three references. Do not delete, replace or silently upgrade them. They remain independent reference implementations and source-level reverse-engineering material; they are not required Sharnou build/runtime dependencies.
- Do not bypass the existing build rules to compile upstream Rust/C sources. No MSVC, Clang, Visual Studio, MSBuild, CMake, downloaded compiler/toolchain, external assembler/linker, or package-manager dependency-resolution step is permitted.

### E.3.6.2 — Independent Sharnou decoder architecture and contract

- Design Decoder A as a Sharnou-owned table-driven decoder and Decoder B as an independently designed Sharnou-owned state-machine decoder.
- Keep iced-x86 and Zydis/Zycore pinned as independent references; source-level reverse engineering and algorithm comparison remain part of the plan. Any already-present reverse-engineering utility must be path/version/hash pinned and may not become a build dependency.
- Define a versioned normalized decode contract, invalid/truncated/unsupported semantics, independent expected-result policy, A/B independence matrix, and feature-scope matrix.
- R2.1/R2.2 define orthogonal status and byte-boundary semantics; R2.3 defines CPU feature profiles/vendor variation; R2.4 defines exact binary/source provenance and append-only review/qualification/owner-acceptance lifecycle.
- R2.5 closes canonicalization, checked address arithmetic and semantic invariants; R2.6 creates the strict schema and executable positive/negative/tampering tests; R2.7 independently cross-checks all contract artifacts and gates E.3.6.3.
- Do not begin either Sharnou decoder implementation until E.3.6.3 has frozen the vector corpus and independently reviewed expected results.

### E.3.6.3 — Frozen AMD64 corpus

Create versioned, immutable golden vectors with specification-derived expected normalized results, exact bytes/address/mode/feature context, provenance and SHA-256 integrity. Include bounded Stage0 samples with exact source and binary lineage. Changes create a new corpus version.

### E.3.6.4–E.3.6.8 — Implementation and qualification

1. E.3.6.4: implement Decoder A against the frozen corpus.
2. E.3.6.5: implement Decoder B independently; it must not share Decoder A's opcode tables, parser, semantic rules or intermediate decoding state.
3. E.3.6.6: compare A and B independently against the frozen expected results; retain every mismatch.
4. E.3.6.7: perform actual Windows build/execution only with an approved Sharnou-owned toolchain. If absent, remain BLOCKED; do not substitute an external compiler or simulated run.
5. E.3.6.8: archive exact source, tool, corpus, Windows runner, output and hash evidence.

### Sharnou-wide independence principle

The central proposed standard is [SIES 1.0](SHARNOU-INDEPENDENT-ENGINEERING-STANDARD.md). Each Sharnou project must own its core implementation, publish versioned interfaces, declare every dependency and trust boundary, validate external inputs, preserve independent tests, and produce its own reproducible qualification evidence. Shared protocols may be reused only through explicit versioned contracts and independent boundary validation. Apply the policy in each repository's own read-first process; this compiler milestone does not silently modify the Engine, IDE, DevAgent, Graphics Compiler or Honour War repositories.

**Current status:** E.3.6.2 architecture artifacts are proposed for review; no decoder code, frozen corpus, native build, workflow dispatch or promotion is claimed.


## H.4.0-E.3.6.2-R1 - Windows source-encoding CI repair

**Status: WINDOWS CI PASS on corrected exact head; historical failures preserved.**

The Stage 7A workflow previously rejected all non-ASCII bytes, contradicting the repository policy that permits valid UTF-8 without a BOM. Four E.3.6.2 runs failed at this same validator before Stage 7A executed. The repair replaces the byte-greater-than-127 test with strict UTF-8 decoding, explicit BOM rejection, NUL rejection and four validator regression cases. The validator scans the same repository file extensions as before.

- Repair script: `Tests/Test-SourceEncoding.ps1`.
- Workflow: `.github/workflows/stage7a-control-flow.yml`.
- Exact tested head: `6f9a96d66b7c850ffc49eee26c74a35c93f1f75e`.
- Windows run: [46856299966](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46856299966) - SUCCESS.
- Encoding cases: 4/4; repository files: 30/30; Stage 7A: 23/23; zero failed/skipped required steps.

The original failures (46847102399, 46847738980, 46848021154, 46848923781) remain historical evidence. No compiler source or PE verifier behavior changed. This repair does not accept E.3.6.2 architecture, freeze the E.3.6.3 corpus, authorize Decoder A/B implementation, promote a baseline, or authorize merge.

### Next dependency-ordered milestones

1. **E.3.6.2-R2 - Decoder contract and schema consistency audit.** Audit normalized status semantics, input/consumed-byte invariants, nested operand/address schemas, feature-profile legality, invalid/truncated handling, canonical schema identity and decision-record consistency. Deliver a defect register and corrected specification artifacts only where a concrete inconsistency is demonstrated.
2. **E.3.6.2-R3 - Independent architecture and feature-scope acceptance review.** Cross-check Decoder A/B independence, shared-code boundaries, full supported-feature declarations, reference preservation and every unresolved architectural behavior. Owner acceptance is required.
3. **E.3.6.3-A - Official manual provenance.** Pin exact Intel/AMD document bytes, revisions, errata/change notices and SHA-256 values. Do not treat landing pages as document-byte evidence.
4. **E.3.6.3-B - Specification-derived vector derivation.** Produce independently derived vectors with exact bytes, mode, address, feature profile, consumed-byte semantics, expected normalized result and controlling document section/page. Preserve vendor-specific differences and unresolved cases.
5. **E.3.6.3-C - Immutable corpus freeze.** Canonicalize, hash and freeze the accepted corpus and provenance manifest as a new immutable version. No decoder implementation before this gate.
6. **E.3.6.4 / E.3.6.5 - Independent Decoder A and B implementations.** Implement separately; do not share opcode interpretation, parser state, opcode tables or semantic logic.
7. **E.3.6.6 - Three-oracle differential qualification.** Compare each decoder independently with specification-derived expected results; preserve all mismatches.
8. **E.3.6.7 / E.3.6.8 - Approved Windows qualification and evidence closure.** Use only an approved Sharnou-owned toolchain. If unavailable, remain BLOCKED; never substitute a prohibited external toolchain.

**Hard gates:** preserve iced-x86 v1.21.0, Zydis v4.1.1 and Zycore v1.5.2 at their exact pins; no prohibited compiler/build tool; no RE-5 execution, PE verifier modification, baseline promotion, default-branch merge or new PR before the relevant acceptance and successful exact-head qualification.


## H.4.0-E.3.6.2-R2.1 / R2.2 - Status dimensions and byte-boundary semantics

**Status:** DESIGN DRAFT GENERATED / STATIC REVIEW ONLY / OWNER ACCEPTANCE PENDING. Starting head: `c8df3864053aa4d4e3386e052429120dbb5acf9e`. Working branch: `audit/h4-e36-2-decoder-contract`.

### R2.1 - Orthogonal status model

The original single `status` enumeration is superseded by independent dimensions:

- `input_completeness`: `COMPLETE` or `TRUNCATED`.
- `architectural_validity`: `VALID`, `INVALID`, or `INDETERMINATE`, relative to an explicit architecture-profile identity.
- `decoder_support`: `SUPPORTED`, `UNSUPPORTED`, `NOT_EVALUATED`, or `NOT_APPLICABLE`.
- `feature_eligibility`: `NOT_REQUIRED`, `AVAILABLE`, `UNAVAILABLE`, `UNKNOWN`, `NOT_EVALUATED`, or `NOT_APPLICABLE`.

An architecturally valid extension encoding remains `VALID` even where a target CPU lacks the optional feature or one Sharnou decoder does not implement the form. Feature eligibility and decoder coverage are separate dimensions. Cross-field invariants and the legacy status migration rules are in `Docs/H4.0-E.3.6.2-R2.1-R2.2-Status-and-Boundary-Semantics.md`.

### R2.2 - Byte and recovery semantics

- Canonical input is a bounded byte window (v1 maximum 64 bytes); the 64-byte cap is a contract resource limit, not an ISA rule.
- The AMD64 decoder logically examines no more than the first 15 bytes and may not read outside the supplied span or at offset 15 or later.
- `bytes_examined` is a sequential logical examination count, not an instruction length.
- `instruction_length` and `instruction_bytes_hex` exist only for complete, architecturally valid encodings; exact valid length is 1..15.
- Invalid, truncated, and indeterminate results have no architectural instruction length or next address. A valid-but-unsupported encoding may still provide its exact length and safe cursor advance.
- No automatic bytewise recovery is performed by the decoder. A higher-level scanner may later offer a named heuristic policy, recorded separately.
- 15-byte exact, shorter-plus-trailer, 15-byte incomplete, and 16-byte supplied-window cases are distinct and mandatory tests.

AMD APM Volume 3, publication 24594, revision 3.37 (July 2025), sections 1.1.1 and 1.1.2, is a preliminary cross-check for the 1-to-15-byte limit. Final Intel/AMD document-byte and errata pinning remains E.3.6.3-A; the cited document is not treated as the final frozen oracle package.

### R2 deliverable order

1. R2.1/R2.2 semantics draft (generated; owner review pending).
2. R2.3 feature profile, unknown/present/absent semantics, vendor variation.
3. R2.4 provenance requirements and review/owner-acceptance lifecycle.
4. R2.5 canonicalization, address arithmetic, and remaining semantic invariants.
5. R2.6 strict machine-readable schema and positive/negative semantic-validator corpus.
6. R2.7 independent consistency audit across architecture, matrices, schema, corpus rules, and decision record; owner acceptance.

No schema or decoder implementation is authorized by this draft. E.3.6.3 corpus derivation remains blocked until E.3.6.2 acceptance; Decoder A/B remain blocked until E.3.6.3 corpus freeze. No compiler source, PE verifier, RE-5, baseline, or workflow-policy changes are included.


### R2.1/R2.2 exact-head qualification record - 2026-12-02

The R2.1/R2.2 specification draft at exact head `40016f978e2bc261b9e91a34efcaace14bf74055` passed the repository's Windows workflow in [run 46861178513](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46861178513): source-encoding regression 4/4, repository scan 31/31 valid UTF-8/no-BOM files, existing Stage 7A 23/23, no failed workflow steps. This is not decoder/schema/corpus execution; those remain unimplemented. R2.1/R2.2 owner acceptance is pending, and R2.3-R2.7 remain outstanding.


### R2.1/R2.2 refinement - candidate extent

Revision `R2.1-R2.2-draft-3` introduces `candidate_extent` separately from architectural `instruction_length`. A syntactic candidate span may be known even for an invalid or architecturally indeterminate form; it remains diagnostic evidence and does not authorize automatic advancement. Candidate states are `DETERMINED`, `INCOMPLETE`, `EXCEEDS_15`, and `UNDETERMINED`. Fifteen prefix bytes alone prove the encoding would exceed the 15-byte maximum because no opcode can fit; offset 15 is not read. Only architecturally valid complete candidates expose `instruction_length` and `next_decode_address`. This is a specification refinement only; no schema/decoder implementation is present.


### R2.1/R2.2 revision 3 qualification - 2026-12-02

Revision `R2.1-R2.2-draft-3` passed the Windows repository workflow at exact design head `faf306f4bdd612a37db3c615ec00cb30301e9c33` in [run 46862177705](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46862177705): source files 31/31, Stage 7A 23/23, all workflow steps successful. The revision adds `candidate_extent` independently of architectural `instruction_length`, and distinguishes 15 prefixes at exactly 15 supplied bytes (already overlength) from a shorter incomplete prefix stream. No decoder/schema/corpus behavior is executed by that workflow; owner acceptance is still pending.


## H.4.0-E.3.6.2-R2.3 - CPU Feature-Profile and Vendor-Variation Semantics

**Status:** DESIGN DRAFT GENERATED / STATIC SOURCE CROSS-CHECKED / WINDOWS WORKFLOW QUALIFICATION PENDING. Starting head: `a0fdf991fafcfbb4359b6524ca984171429968d0`. Working branch: `audit/h4-e36-2-decoder-contract`.

R2.3 defines a versioned architecture/CPU profile, raw CPUID evidence, vendor-scoped feature facts, compound/versioned feature requirement expressions, heterogeneous processor-set aggregation, guest-visible CPUID semantics, and a separate OS-managed state context.

### Core contract

- Profile kinds: `REFERENCE_ARCHITECTURE`, `OBSERVED_LOGICAL_PROCESSOR`, `VM_GUEST_VIEW`, `PROCESSOR_SET`, `FLEET_TARGET`.
- Feature facts: `PRESENT`, `ABSENT`, `UNKNOWN`, `NOT_APPLICABLE`.
- Vendor applicability: `APPLICABLE`, `NOT_APPLICABLE`, `UNKNOWN`, `NOT_EVALUATED`.
- Preserve exact CPUID leaf/subleaf inputs and EAX/EBX/ECX/EDX outputs, max-leaf/subleaf preconditions, query status, scope, and governing mapping rule. Do not infer absence from a missing query or unvalidated subleaf.
- Feature expressions: `ALL_OF`, `ANY_OF`, `AT_LEAST`, `VERSION_AT_LEAST`, `FEATURE`, with explicit three-valued evaluation.
- For code migratable across a CPU set, use a conservative intersection; preserve each logical processor's facts. Use the guest-visible CPUID view for VM guests.
- Keep hardware feature availability separate from OS-managed state prerequisites (OSXSAVE, XCR0, IA32_XSS/XFD where vendor documentation requires them). State readiness does not establish general safe-to-execute status.

### Evidence-backed examples

- Intel SDM Volume 1 253665-093US (September 2026): AVX10 version enumeration; discrete feature flags such as VAES remain conjunctive with AVX10.1 for affected instructions. The same SDM documents CPUID leaf/subleaf validity, hybrid logical-processor identity, XSAVE state requirements, and XFD.
- AMD APM Volume 1 24592 Rev 3.24 (2025-08-08): CPUID-based feature detection and guest-visible CPUID requirements for virtualized execution.
- AMD APM Volume 2 24593 Rev 3.44 (2026-03-06): current system-programming reference candidate for CPUID/system context.
- AMD APM Volume 3 24594 Rev 3.37 (2025-07-02): instruction-specific feature flags; LZCNT maps to ABM CPUID 80000001h ECX[5]; XOP/TBM require vendor-specific map/feature/encoding treatment.

Exact official document bytes, change notices/errata, source-page mappings and SHA-256 values remain E.3.6.3-A. The companion CSV identifies candidate mapping examples and explicitly marks unfinished field pins; it is not a frozen instruction corpus.

### Deliverables

1. `Docs/H4.0-E.3.6.2-R2.3-CPU-Feature-Profile-and-Vendor-Variation.md` - normative design draft.
2. `Docs/H4.0-E.3.6.2-R2.3-Feature-Profile-Evidence-Matrix.csv` - candidate mapping/evidence status matrix.
3. Architecture document and machine-readable decision record updated with R2.3 reference.

No CPUID collector, decoder, schema, test executable, golden vectors, corpus freeze, PE verifier change or toolchain change is included.

### Next sequence

- R2.4: binary provenance and review/owner-acceptance lifecycle.
- R2.5: canonicalization, checked address arithmetic and semantic invariants.
- R2.6: strict machine-readable schema and positive/negative semantic-validator suite.
- R2.7: independent cross-artifact consistency and owner acceptance.

E.3.6.3-A official source-byte pinning and E.3.6.3-B specification-derived instruction vectors remain later gates. Decoder A/B implementation remains blocked until the corpus is accepted and frozen.


### R2.3 exact-head Windows workflow record - 2026-12-02

R2.3 design revision `R2.1-R2.3-draft-2` at exact head `1c6ae64aa91628d7e9c5ed565a3fc0e5f33d99d0` passed Windows workflow [46866311467](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46866311467): source encoding 4/4; repository files 32/32 valid UTF-8/no-BOM; existing Stage 7A 23/23; all steps successful. This qualifies repository integrity and the existing Stage 7A regression only; no CPUID collector/feature evaluator/schema/decoder is executed. R2.3 remains a specification draft. Next: R2.4 provenance/lifecycle, R2.5 canonicalization/invariants, R2.6 schema/semantic tests, R2.7 consistency/acceptance.


### R2.4 status - 2026-12-02

R2.4 binary provenance/review lifecycle design is committed at `a087c0ddb5419aab4317674e3358caf313c1524d` and passed exact-head Windows workflow [46868880317](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46868880317): 33/33 repository files valid UTF-8/no-BOM; existing Stage 7A 23/23; all steps successful. This run does not execute provenance or lifecycle semantics. R2.4 remains a design draft pending owner review and later R2.6 executable validation. Next: R2.5 canonicalization/address invariants, R2.6 schema/semantic tests, R2.7 cross-artifact consistency.


## E.3.6.2-R2.5 - Canonicalization, checked address arithmetic and semantic invariants

**Status:** DESIGN DRAFT GENERATED / STATIC CONSISTENCY REVIEW PERFORMED / WINDOWS REPOSITORY WORKFLOW PASS / EXECUTABLE SEMANTIC VALIDATION NOT RUN. Starting HEAD: 4e902a4dfb541eb111f1f617b9ec9895c85fb8ca. Branch: audit/h4-e36-2-decoder-contract; existing PR #128 remains open/draft/unmerged.

R2.5 defines SHARNOU-JCS-1 (RFC 8785), exact record digest scope/domain separation, canonical bytes/hashes/u64/u32/signed values/timestamps, stable reason-code candidates, checked arithmetic without silent wrapping, relative-target/RIP-relative calculations, and fail-closed PE RVA/file-offset/preferred-VA mapping.

It joins R2.1/R2.2 result and byte constraints, R2.3 CPU/vendor feature evidence and three-valued expressions, and R2.4 artifact provenance, transformation DAG, exact CI evidence and owner-decision lifecycle. The companion CSV maps 45 invariants to R2.6 validator cases. Contradictions include length mismatch, fabricated next address, overflow, ambiguous PE mapping, hash mismatch, lineage cycle, stale/missing owner event, and feature-profile scope errors.

R2.5 is specification-only: no schema, canonicalizer, semantic validator, decoder or corpus. Manual-byte/errata pinning and instruction-specific wrap rules remain E.3.6.3-A. No compiler source, PE verifier, RE-5, baseline or reference pin changed.

**Next:** R2.6 strict JSON Schema and executable JCS/semantic validation with positive, negative, boundary, malformed, tampering, overflow and lifecycle tests; then R2.7 cross-artifact consistency and final E.3.6.2 owner acceptance.


### R2.5 exact-head Windows workflow result - 2026-12-02

R2.5 design commit `83afc4b7046e42cd2f7f2b24a25aecb1992a016c` passed existing Windows workflow [46887144284](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46887144284), job `143481167059`: strict source-encoding regression 4/4; repository files 34/34 valid UTF-8/no-BOM; existing Stage 7A 23/23; all required steps successful. This proves repository/source integrity and the existing Stage 7A suite only. It does not run JCS canonicalization, R2.5 hash/address/PE/feature/provenance/lifecycle semantic validation or any decoder. R2.5 remains a design draft pending owner review and R2.6 executable validation. Next: R2.6 schema/semantic tests, then R2.7 cross-artifact closure and owner acceptance.


## E.3.6.2-R2.6 - Strict record schema and executable semantic validation

**Status:** MILESTONE PLAN GENERATED / IMPLEMENTATION NOT STARTED / WINDOWS EXECUTION NOT RUN. Owner review is deferred at the user's direction until a native Sharnou executable is available; no review request is being made.

R2.6 will convert the R2.1-R2.5 contract into a strict JSON Schema and an executable, deterministic validator. It is divided into R2.6.0 architecture/host contract, R2.6.1 schema, R2.6.2 duplicate-key-aware parser and SHARNOU-JCS-1 canonicalizer, R2.6.3 semantic validator, R2.6.4 fixtures, R2.6.5 Windows runner/CI and R2.6.6 regression closure.

The planned validator host is Windows PowerShell 5.1 with inbox .NET Framework APIs. No Sharnou compiler .EXE, C/C++ compiler, linker, Python, Node.js, SDK, package manager or downloaded dependency is required to run these contract tests. After the script is actually committed, the Windows command will be:
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File .\Tests\Test-R2.6.ps1
The script does not exist yet; do not run or report this command as available until implementation is committed. This validates the contract/validator only, not the Sharnou compiler executable.

R2.6 must provide at least 10 valid fixtures and negative/boundary/tampering coverage for all 45 R2.5 invariants, with exact expected reason codes and input hashes. It must reject unsupported schema keywords/capabilities instead of silently ignoring them. It must produce deterministic outputs and exit codes. The exact-head Windows workflow must execute the new R2.6 suite before claiming executable validation.

No Decoder A/B, corpus freeze, PE verifier modification, RE-5, baseline replacement, external toolchain, package installation, PR merge or default-branch promotion is authorized.


### R2.6 milestone-plan Windows evidence

The R2.6 plan commit bd2c0e7c31f234caa557de6e84325fa11f0fbc68 passed Windows run [46891438934](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46891438934): encoding 4/4, repository scan 35/35, existing Stage 7A 23/23, all workflow steps successful. This is repository integrity and existing compiler regression evidence only. It does not execute any R2.6 schema/parser/canonicalizer/semantic-validator tests. R2.6 implementation remains NOT STARTED.


### R2.6 plan final status-head workflow - 2026-12-02

- R2.6 plan and matrix commit: bd2c0e7c31f234caa557de6e84325fa11f0fbc68.
- Plan-head Windows run [46891438934](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46891438934): PASS; source encoding 4/4; repository 35/35 UTF-8/no-BOM; Stage 7A 23/23.
- Persisted status head before this evidence update: 47e4397c74879d9fd4c1da9e00e184aecbac6ab7.
- Exact-head Windows run [46891679758](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46891679758): PASS; source encoding 4/4; repository 35/35 UTF-8/no-BOM; Stage 7A 23/23; all steps successful.
- Neither run executes the planned R2.6 schema/parser/JCS/semantic validator or R2.6 fixtures. R2.6 implementation remains NOT STARTED.
- Owner review remains deferred until a native Sharnou executable exists, per the user's direction. No review request is made.


### R2.6 matrix traceability correction and Windows evidence - 2026-12-02

- Expanded R2.6 validation matrix to 99 data rows and 8 columns.
- The 45 additional negative rows map one-to-one to every R2.5 invariant CAN-001 through CAN-045; each preserves its original invalid condition and expected reason code.
- Static checks confirmed 99 data rows, consistent 8-column shape, 45 unique mapped invariant IDs, and inclusion of CAN-045.
- Exact-head Windows run [46892411399](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46892411399), commit 04e8323ab59b13be780773d4a8c42253bd3a5682: PASS; source encoding 4/4; repository files 35/35 valid UTF-8/no-BOM; Stage 7A 23/23; all workflow steps successful.
- This Windows run executes repository encoding and existing Stage 7A only. It does not execute the R2.6 validator or fixtures; R2.6 implementation remains NOT STARTED.
- Owner review remains deferred until native Sharnou executable availability, as explicitly requested. No review request is made.


### R2.6.1 schema v1.0.0 - 2026-12-02

R2.6.1 generated the first strict normalized AMD64 record schema at `Schemas/E3.6.2/normalized-amd64-record.schema.json`. Schema ID: `SHARNOU.E3.6.2.NORMALIZED_AMD64_RECORD`; version: `1.0.0`; declared dialect: Draft 2020-12; contract revision: `R2.1-R2.5-draft-1`. The schema defines a five-property envelope and closed nested core objects for record identity, input, decode result, architecture context, CPU profile, provenance, normative sources, decoder observation, qualification and lifecycle history. Structural checks are separated from R2.6.3 semantic invariants.

The R2.6 validator host proposal is updated to Python 3.13 standard library because the user reports Python 3.13 is installed and confirmed continuing with this approach. Use isolated `python -I -S`; no third-party package, package install, network download, external toolchain or Sharnou compiler executable. This supersedes the earlier PowerShell 5.1 host proposal for R2.6 only. The actual runner is not yet implemented.

R2.6.1 is a schema draft with generation-time static audit only; no Python/Windows execution or fixture qualification. Next: R2.6.2 strict parser, duplicate-key rejection, explicit schema-keyword subset validator and SHARNOU-JCS-1 canonicalizer.


### R2.6.1 exact-head Windows repository workflow - 2026-12-02

Commit `dfdfda17f4b68efbcbf97d6c53afd56c2c21db86` passed PR workflow [46897746706](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46897746706) on exact PR head; Windows Server 2025 x64; source encoding 4/4; repository 36/36 UTF-8/no-BOM; Stage 7A 23/23; all steps successful. The PR workflow checked out merge commit `4fdd852c7e5452e4a2c113d397a2a445581ad320`, combining base `0204cdb41d9b5c05e8cb413c9b36c843b21d9d24` and the exact feature head. This workflow did not execute R2.6 schema validation or Python tests. R2.6.1 remains a schema draft/static audit; R2.6.2 is next.


### R2.6.2 strict parser/JCS implementation source - 2026-12-02

Generated `Tools/R2_6/contract.py` and `Tests/R2_6/test_r2_6_2.py` (35 standard-library unittest cases), consuming the pinned R2.6.1 schema v1.0.0. The source implements strict UTF-8/JSON parsing with duplicate-key rejection before object construction; BOM/NUL/lone-surrogate rejection; safe-integer-only numeric parsing; SHARNOU-JCS-1 UTF-16 key ordering and array-order preservation; domain-separated record digest; and a fail-closed 21-keyword schema subset validator. The implementation is source-generated/static-reviewed only; tests have not yet been executed. The R2.6 validator host is Python 3.13 standard library in isolated mode (`python -I -S`), superseding the original PowerShell 5.1 proposal. R2.6.5 will add the local runner and CI command; R2.6.3 remains next after tests pass.


### R2.6 Python runtime minimum correction - 2026-12-02

Windows Server 2025 was observed with Python 3.12.10. The R2.6 code uses no 3.13-only feature; the minimum is Python 3.12 while Python 3.13 remains supported. No runtime/package installation is permitted. The first workflow attempt also found that the source-encoding validator rejected valid zero-byte Python package marker files; this was fixed with `AllowEmptyCollection` and an empty-file regression. Runs 46901075983 and 46901293053 stopped before the Python tests because of the initial version mismatch; no test pass is claimed.


### R2.6.2 execution evidence - 2026-12-02

Windows run [46902198847](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46902198847) passed on exact PR head `23060a4aebc954ad4000b6b1093ce2132304c07b`: R2.6.2 35/35; source encoding 5/5 cases and 42/42 files; Stage 7A 23/23; all steps successful. Python 3.12+ is the supported minimum and user Python 3.13 is supported. The early runner/CI integration was advanced to qualify the parser before R2.6.3. This proves only the strict parser, declared 21-keyword schema subset and JCS tests; no R2.6.3 semantic invariants or CAN-001..CAN-045 closure are claimed. Next: R2.6.3 semantic validator.


## R2.6.3.4 exact CI qualification and lifecycle evidence binding - 2026-12-02

Implemented exact caller-supplied CI evidence binding for `qualification.status=PASS` and OWNER_ACCEPTED lifecycle events. The validator now compares exact repository/commit/head, workflow path/blob, run/attempt/job, runner, command, suite identity/hash, step conclusions/counts, result artifact identities and evidence SHA-256 set. Failed runs/steps are rejected. Any deferred required evidence makes `ValidationReport.passed` false.

Exact-head Windows PR run [46910944516](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46910944516) passed on commit `ab21d0fb3624a993221f03b6ed1a2bf9f3acd186`: 120/120 R2.6 tests (50 parser/schema/JCS + 70 semantic), source encoding 5/5, repository 45/45 UTF-8/no-BOM, Stage 7A 23/23. All required workflow steps succeeded.

This closes only the current R2.6.3.4 implementation and regression scope. The 99-row matrix and 45 mapped-negative rows are not yet equivalent to an executable fixture corpus. Next: R2.6.3.5 invariant-to-test coverage audit, then R2.6.4 executable fixtures for every required row. No decoder/corpus freeze, PE verifier, RE-5, external toolchain, promotion or merge. Owner review remains deferred until a genuine native Sharnou executable is available.


### Final status-head qualification - 2026-12-02

- Intermediate status/documentation commit: `80d8ff48892cd2f44341ddc3332debeb44db09e8`.
- Final status/evidence commit: `6c3ddeaac2ab41aad10a6d10977977b5b07f51fa`.
- Intermediate status-head PR Windows run [46911518408](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46911518408): SUCCESS on exact head `80d8ff48892cd2f44341ddc3332debeb44db09e8`; R2.6 120/120; source encoding 5/5; repository 45/45 UTF-8/no-BOM; Stage 7A 23/23.
- Final status-head PR Windows run [46911929426](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46911929426): SUCCESS on exact final head `6c3ddeaac2ab41aad10a6d10977977b5b07f51fa`; Windows Server 2025 x64; R2.6 120/120; source encoding 5/5; repository 45/45 UTF-8/no-BOM; Stage 7A 23/23; all required workflow steps successful.
- The run executes the strict parser/schema-subset/JCS and current semantic validator tests plus the existing Stage 7A suite. It does not execute a Sharnou decoder, freeze the E.3.6.3 corpus, or establish a native self-hosted Sharnou compiler executable.


### Final repository-head reconciliation - 2026-12-02

- Final source/status/documentation head: `b2afb1e1940c298400bb172a22360205498d763d`.
- Exact-head Windows PR run [46912331385](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46912331385): SUCCESS; R2.6 120/120; source encoding 5/5; repository 45/45 UTF-8/no-BOM; Stage 7A 23/23; all required steps successful.
- PR #128 remains OPEN / DRAFT / UNMERGED. No owner review requested; review remains deferred until a genuine native Sharnou executable exists.


## R2.6.3.5 complete — CAN invariant-to-test audit (2026-12-02)

R2.6.3.5 is implemented and its source/test candidate passed exact-head Windows Server 2025 x64 CI on commit `f41bf8f34884ba6fb65f94cc642f4ffc42e0b6a1`, run [46920307005](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46920307005): 146/146 integrated Python tests, 5/5 source-encoding regression checks, 46/46 repository files valid UTF-8 without BOM, and Stage 7A 23/23. All required steps succeeded.

The 45-row `R2.6.3.5-Invariant-Test-Coverage.csv` now binds CAN-001..CAN-045 to executable negative/positive regression methods and stable reason codes. A five-test coverage audit is integrated into the canonical R2.6 runner and guards matrix order, reason-code alignment, method presence, negative reason assertions and positive acceptance assertions.

**Next dependency gate: R2.6.4 — executable fixtures for the full 99-row validation matrix.** Preserve the qualified R2.6.3.5 coverage mapping and do not treat traceability metadata as a substitute for runnable fixtures. Decoder A/B implementation, golden-corpus freeze, PE verifier promotion, RE-5, compiler promotion, PR merge and default-branch integration remain outside this authorization. PR #128 remains open/draft/unmerged; owner review remains deferred until a genuine native Sharnou executable is available.


## R2.6.4 complete — 99-row executable fixture corpus (2026-12-02)

R2.6.4 passed exact-head Windows Server 2025 x64 CI on PR head `cc77163c120e67ac9a6f81e16c510f813489eecc`, run [46924966227](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46924966227). The integrated R2.6 runner passed 168/168 tests (R2.6.2 50; R2.6.3 92; R2.6.3.5 audit 5; R2.6.4 fixture suite 21), source encoding 5/5, repository 49/49 UTF-8/no-BOM and Stage 7A 23/23; all workflow steps succeeded.

All 99 validation-matrix rows are represented in `Tests/R2_6/fixtures/r2_6_4/fixture-manifest.csv`, mapped to executable positive/negative test methods, expected outcomes and stable reason codes. The canonical runner enforces matrix parity, row order, method existence, positive acceptance assertions, exact negative reason assertions and preservation of the 45 CAN mappings. PowerShell 5.1 fixture execution, exit-code behavior and deterministic repeated output are tested. Ten fixed byte vectors check record consistency only and do not qualify a decoder.

**Next gate: R2.7 — cross-artifact consistency audit.** No Decoder A/B, decoder golden-corpus freeze, PE verifier promotion, RE-5, compiler promotion, PR merge or default-branch update. PR #128 remains open/draft/unmerged. Owner review remains deferred until a genuine native Sharnou executable is available.


## R2.7 — Cross-artifact consistency audit (2026-12-02)

R2.7 is the next dependency gate after qualified R2.6.4. It compares authoritative architecture and R2.1–R2.5 semantics against the normalized record schema, strict parser/JCS, semantic validator and reason codes, 99-row validation matrix, 99-row fixture manifest, preserved iced-x86/Zydis/Zycore pins, decision record, and exact-head execution evidence.

The work is split to keep discrepancies reproducible and repairs bounded:
- **R2.7.1 — Contract Identity & Fixture Exit-Code Reconciliation:** current schema/version/consumer/decision identity; explicit 0–4 fixture exit taxonomy; injected internal-error and unknown-fixture tests; isolated runner and Windows CI.
- **R2.7.2 — Architecture-to-Contract-to-Schema Crosswalk:** R2.1 status, R2.2 byte/address boundaries, R2.3 CPU profiles, R2.4 provenance/lifecycle and R2.5 arithmetic/invariants reconciled against schema and validator.
- **R2.7.3 — Reason-Code Registry & Fixture Coverage Closure:** CAN-001..CAN-045, all 99 manifest rows, reason identifiers, positive controls, negative assertions and runner imports.
- **R2.7.4 — Reference & Provenance Identity Reconciliation:** exact iced-x86 v1.21.0, Zydis v4.1.1 and Zycore v1.5.2 commits/inventory hashes and their distinct hash semantics.
- **R2.7.5 — Evidence-Binding and Closure Audit:** exact source/workflow/run/job/test evidence, discrepancy register, and final exact-head Windows qualification.

**Current status:** R2.7.1 exact-head Windows qualification documented. R2.7.2 machine-checkable crosswalk generated (86 rows); candidate exact-head Windows qualification passed (run 46972254637), with final documented-head requalification pending. Full R2.7 is not complete. Decoder A/B, corpus freeze, PE verifier promotion, RE-5, compiler promotion, owner review, merge and default-branch update remain separately gated. Owner review stays deferred until native Sharnou executable availability.

### R2.7.1 — Contract Identity & Fixture Exit-Code Reconciliation — candidate qualified

The implementation corrects the harness error taxonomy and schema/decision identity drift. The explicit mapping now returns exit 3 for unsupported required capabilities and validator internal errors, and exit 4 for fixture expectation mismatches and fixture harness failures (including unknown fixture IDs). Regressions inject an internal validator exception and invoke an unknown fixture through a subprocess.

The R2.7.1 isolated cross-artifact runner verifies schema 1.3.0 identity and current consumers, the 99-row matrix/manifest parity, 45 CAN mappings, and exact iced-x86/Zydis/Zycore identities. Windows run [46932818353](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46932818353), candidate head `75766b8670830c7a8ee6abf1258492de6a9b6f54`, passed: R2.6 170/170; R2.7.1 9/9; source encoding 5/5; repository 55/55 UTF-8/no-BOM; Stage 7A 23/23; all workflow steps successful.

The prequalification failure [46932730105](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46932730105) is retained. Its two failures were exact-text test-assertion mistakes, repaired before run 46932818353.

**Next:** requalify the subsequent decision-record status commit on its exact head; then R2.7.2 Architecture-to-Contract-to-Schema Crosswalk. R2.7 remains incomplete until R2.7.2–R2.7.5 close with exact-head evidence and zero unresolved blocking contradictions.


### R2.7.2 — Architecture-to-Contract-to-Schema Crosswalk — generated / qualification pending

Generated the 86-row JSON/CSV crosswalk: 41 requirement-level rows for R2.1–R2.5 and 45 CAN invariant rows. Each invariant row binds the R2.5 matrix, the R2.6.3.5 coverage record, exact validator functions/reason codes, test methods and its R2.6.4 fixture-manifest identifier. JSON Schema pointers are machine-audited against schema v1.3.0, and source files are pinned by Git blob SHA-1 in the crosswalk.

The new R2.7.2 tests verify source identities, schema pointers, code symbols, reason-code presence, fixture links and the unchanged 99-row corpus. The isolated R2.7 runner now includes both R2.7.1 and R2.7.2.

The report explicitly marks implementation limits: no decoder-level physical read proof, no native CPUID capture agent, no frozen exhaustive vendor mapping or official manual byte set, conditional artifact/tool byte closure, no independently trusted external lifecycle anchor, no CPU-profile-local digest profile, no standalone reason-code registry yet, and no full Draft 2020-12 conformance claim.

**Status:** CANDIDATE EXACT-HEAD WINDOWS PASS (run 46972254637); final documented-head requalification pending. Next target after final-head pass: R2.7.3 — Reason-Code Registry & Fixture Coverage Closure. PR #128 remains OPEN / DRAFT / UNMERGED; Decoder A/B, frozen corpus, PE verifier promotion, RE-5, compiler promotion and owner review remain separately gated.


The candidate Windows pass is bound to head `105366f68875f75e27cbca45d83ee71d2e0b252f`: R2.6 170/170, R2.7.1+R2.7.2 22/22 (including R2.7.2 13/13), source encoding 4/4, repository 57/57 UTF-8/no-BOM and Stage 7A 23/23. Run [46972254637](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46972254637) succeeded on Windows Server 2025. Later docs/status commits must be checked on their exact final head.


### R2.7.3 candidate Windows qualification — PASS

Exact candidate head `fd60c7128ec105b29364559dc04d39e1b72a945d`; workflow [46977189793](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46977189793), Windows Server 2025 / `windows-2025-vs2026`, job `windows-stage7a`.

- R2.6: 170/170.
- Combined R2.7.1–R2.7.3: 77/77.
- Repository encoding: 60/60 UTF-8/no-BOM.
- Stage 7A: 23/23.
- All steps: SUCCESS.

The protocol's physical memory-read gate now includes exact-byte hardware watchpoints and page guards, but no native run is possible until actual Decoder A and Decoder B entry points exist. Keep this as a hard E.3.6.4/E.3.6.5 gate.

After final documented-head requalification, next: **R2.7.4 — Reference & Provenance Identity Reconciliation**. Then R2.7.5 — Evidence-Binding and Closure Audit. Full R2.7 remains incomplete until both gates pass with zero unresolved critical/high identity contradictions.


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


## R2.7.6 — Final Evidence Register Synchronization and Technical Closure Audit

**Status:** IMPLEMENTATION GENERATED / EXACT-HEAD WINDOWS QUALIFICATION REQUIRED.

R2.7.5 passed on exact head `8593a6c4dceac160eb9ffd2fb5c1f6e9120fd0f6`, run 46986032898/job 143839867865, with R2.6 170/170, R2.7.1–R2.7.5 112/112, encoding 5/5, repository scan 65/65 and Stage 7A 23/23. The artifact JSON and all 74 source bindings are retained under the R2.7.6 evidence path. R274-D-001 and R274-D-002 are closed.

R2.7.6 adds an immutable previous-run evidence record, a 10-test evidence reconciliation suite, a combined runner update and workflow labels/schema for final-head qualification. It must pass R2.6 170, R2.7 combined 122, encoding 5, repository scan and Stage 7A 23 on the exact commit that contains this milestone. The generated evidence artifact must be downloadable and hash-verified.

**Next dependency order after R2.7.6:** (1) formal E.3.6.2 owner-review disposition; (2) E.3.6.3-A exact official Intel/AMD PDF pinning, errata and controlling-page mapping; (3) E.3.6.3-B strict vector-schema structural hardening and coverage adjudication; (4) E.3.6.3-C specification-derived vectors and independent cross-checks; (5) E.3.6.3-D immutable owner-accepted corpus freeze; (6) E.3.6.4 two independent native decoder implementations; (7) E.3.6.5 native guard-page/hardware-watchpoint physical-read qualification.

No decoder or corpus promotion is authorized by R2.7.6. Preserve iced-x86 v1.21.0, Zydis v4.1.1 and Zycore v1.5.2. Do not merge PR #128 or #130. Full R2.7 and E.3.6.2 remain incomplete pending their separate owner/native gates.


### R2.7.6 prequalification defect and corrective increment

Run 46990420469 failed the combined R2.7 step on exact head `9e56af6329e30a6a7fbb9083f195e1a1b0ce842b`: R2.6 passed 170/170; the combined R2.7 suite ran 122 tests and had 17 failures. These were traceability/diagnostic regressions: stale R2.7.2/R2.7.3 Git blob pins for the four updated source files (16 assertions including R2.7.5 cross-binding checks) and one writer-message phrase mismatch. The ten new R2.7.6 test cases passed. The corrective commit refreshes both machine registries with prior IDs retained in history, restores the stable writer diagnostic text and reruns the complete exact-head Windows suite.


## Current decoder and physical-read engineering gate — 2026-12-03

R2.7.6 is qualified on exact head 61f4d3fbfe062cbc6bbb268feb4a0ce80f5977a4 (Windows run 46990968374; same-head PR confirmation 46990974571). Full R2.7/E.3.6.2 owner acceptance remains pending. No native Sharnou decoder exists in the inspected source tree; no golden corpus is frozen; the physical-read protocol is a qualification specification, not an execution result.

The required sequence is R2.7.7 protocol/evidence repair → E.3.6.2 owner disposition → E.3.6.3-A official manual byte/hash/errata pinning → E.3.6.3-B vector-schema/scope adjudication → E.3.6.3-C specification-derived vectors → E.3.6.3-D immutable owner-accepted corpus freeze → E.3.6.4-ABI Sharnou native pointer ABI capability → Decoder A → E.3.6.5-A physical-read proof → independent Decoder B → its physical-read proof and differential reconciliation → final Windows qualification.

The adapter must pass exactly min(request_length,15) to a one-instruction decoder. The 16..64-byte caller-window excess and the exact caller request-end quarantine are separate physical-read boundaries. A page guard by itself does not prove a non-page-aligned logical request end. Preserve iced-x86/Zydis/Zycore pins. No PE verifier change, RE-5, baseline promotion, compiler promotion or merge is authorized by these milestones.


## Current engineering state — E.3.6.3-A1 and R2.7.8 — 2026-12-03

The evidence-only R3 gate supersedes the earlier owner-disposition prerequisite. Technical qualification and corpus release do not require a personal owner approval event, signature, declaration, or identity disclosure. Automation must never manufacture `OWNER_ACCEPTED`.

**R2.7.8 exact-head qualification:** head `68471f0e74ba8a389c37f6f1c759ce00ae722148`, tree `0182e58ebf17be311b48a38e0a7e0241a33118df`; Windows push run 47002589324/job 143898966478 and same-head PR confirmation 47002596647/job 143898992466 both SUCCESS. R2.6 170/170; R2.7.1–R2.7.8 129/129; source encoding 5/5; 74 UTF-8/no-BOM repository files; Stage 7A 23/23; 89 tracked source/evidence bindings. Artifact 15670771807, ZIP SHA-256 `01f158f9785cd5325990058a0d97fc8289c6cc45467c722e75a5d7ea1dd2eb2b`, JSON SHA-256 `1f4fd4954b61bdce148183e989285a509b15f00a3c737573a922a7ca37a64a12`.

**E.3.6.3-A1 source result:** Intel SDM Volumes 2A–2D revision 093 have exact byte lengths and SHA-256 values recorded in the R3 source register; all four were downloaded twice using separate .NET transports (HttpClient and HttpWebRequest) and the second byte length/hash matched. Dedicated source-pin run 47001957067 passed 14/14 Windows PowerShell 5.1 tests. Raw PDFs were not retained or uploaded; only metadata manifests and byte identities were kept.

**Still blocked:** Intel Vol1/3A–3D and change/errata byte pinning; Intel document-change link/cover identity mismatch (085/084); AMD individual volume identities and source-use terms. No vectors have been derived and the corpus is not frozen. Do not use AMD-derived manual content in corpus authoring while terms remain unresolved.

**Next sequence:** E.3.6.3-A2 remaining Intel documents/errata → E.3.6.3-A3 AMD publication and rights gate (or explicit source-scope deferral) → E.3.6.3-B closed vector schema/scope → C spec-derived vectors with exact provenance and independent check → D evidence-qualified immutable corpus release. In parallel E.3.6.4-ABI proves the Sharnou native x64 pointer/length ABI. Only after the corpus and ABI gates may Decoder A, DPRB native physical-read proof, independent Decoder B, second physical proof and differential reconciliation proceed.

No decoder/native pointer ABI/physical read/corpus freeze/RE-5/PE-verifier/compiler promotion is claimed. No PR merge or default-branch update.


## Current engineering state — E.3.6.3-A2 completed — 2026-12-03

The source gate is now evidence-only. The E.3.6.3-A2 Windows workflow passed on acquisition head `942ad1001b36bd49413635262a3219cdba848335`, run 47058020890/job 144086196663. All 11 official Intel SDM PDFs (Volume 1, 2A–2D, 3A–3D, Volume 4 and Documentation Changes 252046-085) were acquired as raw bytes and independently re-fetched via a different .NET transport; exact byte length and SHA-256 matched for all 11. PowerShell 5.1 regression/parser suite: 21/21 PASS. Raw PDFs were not persisted or uploaded. See `Docs/H4.0-E.3.6.3-A2-Intel-SDM-Source-Set-Qualification.md` and the R3 source register for the 11 full byte identities.

The previous Document Changes discrepancy is resolved from the official PDF: the cover shows Document Number 252046-085/September 2026; the revision history records -084 as June 2026 and -085 as September 2026. The prior cover attribution to 084 was erroneous.

A2's exact-head Stage 7A qualification: head `942ad1001b36bd49413635262a3219cdba848335`; push run 47058020872/job 144086197318 SUCCESS; R2.6 170/170, R2.7.1–R2.7.8 129/129, encoding 5/5, 75 UTF-8/no-BOM files, Stage 7A 23/23, 90 source bindings. Artifact 15695503800; ZIP SHA-256 `ecdd87b221275287acfd22b71359c27f1d627f37ccb827a831a07853361ea504`; JSON SHA-256 `5a74693838eb1e1088bd32e1f70ef52dd91ca7dd20ef59e4e34bdca85b635250`.

**Next gates:** E.3.6.3-A3 — Intel family/model Specification-Update applicability matrix; E.3.6.3-A4 — AMD APM per-volume bytes and source-use terms. Then E.3.6.3-B closed vector schema/scope; C source-derived vectors; D immutable corpus. Parallel E.3.6.4-ABI must prove native 64-bit pointer/length ABI. The Intel manual set is pinned, but no source vectors are yet derived, the corpus is NOT FROZEN, and native Decoder A/B and hardware physical-read proof are not run. No owner approval is required or claimed.


### Final A2 source acquisition record

Use the final A2 run 47058584672/job 144088066442 (head `88c538f78597a5c9f42a58bf596952c9664cd822`) as the current source-acquisition qualification. It passed 21/21 PowerShell 5.1 regressions and 11/11 independent raw-byte re-fetch checks. Artifact 15695639245 / SHA-256 `b479209c99cf61b30c231a6bab0ba5a829a2dfc449696c60f8c044f8ffe60477`. The earlier successful A2 run 47058020890 remains retained but is superseded for current references.


## New current milestone — E.3.6.3-A3.0 qualified — 2026-12-03

A3.0 establishes the technical separation between universal architectural decoding and product/stepping-specific Specification Update material. The base decoder contract is vendor/mode/architectural-feature scoped; no product SKU or stepping is selected by A3.0. A product Specification Update is only allowed to alter the decode oracle if its exact content establishes a decode rule or feature-gating change; execution errata remain product-specific, not universal expected decoder results. Unresolved potential decode/feature impact blocks A3 closure.

A3.0 exact-head qualification: head `345b9e0ae57281c311aa40299150b5364489bd34`, tree `657f115c577d3a50d0c8c7faf9848ad562149fbb`, run 47060322077/job 144093905050 SUCCESS; 170 R2.6, 132 R2.7, 5 encoding, 77 UTF-8/no-BOM, Stage 7A 23/23, 92 source bindings. Artifact 15697536524, ZIP SHA-256 `4860e6c850544e73ced1218950e14f971c0612c2f69d2e65bee480523ed50dff`, JSON SHA-256 `8d25be3ecc5de225928e95584ab71fe8a6dbf54fddd22f3a534061791cf02d21`.

**Next dependency sequence:** A3.1 pin the three official Intel Specification Update seed PDFs (682436/041, 792254/026, 834774/025), expand discovery to all applicable processor documentation using the stated ISA-feature scope, independently re-fetch each exact byte set. A3.2 classify relevant errata/clarifications and resolve CPUID/stepping applicability. A3.3 build CPUID-to-feature profile mapping. Then A4 pin AMD APM per-volume docs and resolve source-use terms or formally defer AMD-derived corpus scope; B strict vector schema/scope; C source-derived vectors and independent derivations; D immutable evidence-qualified corpus. E.3.6.4-ABI continues in parallel. The Intel manuals are byte-pinned; the three product Specification Update candidates are NOT byte-pinned and no erratum items are adjudicated. Corpus remains not frozen.


## Current progress — E.3.6.3-A3.1 passed for three initial Intel product Specification Update seeds

Three official Intel product Specification Update seed PDFs are now byte-pinned and independently re-fetched:
- 682436 Rev041: 1,394,316 bytes / `fd9a1a7765d25aef72bf5883b9524f8652e4af5d088b033a01b4d0fd598a02a7`.
- 792254 Rev026: 1,276,680 bytes / `281466c1d6a65aff00937e5ed1e9034ed13705bd5020d50ee8dabe92c9c94f6a`.
- 834774 Rev025: 1,373,186 bytes / `1dda00ee76a3f8ac87e6127e31ec935c2ea90e9200f53b95d30599c3049758d7`.

A3.1 acquisition run 47061212933/job 144096897121 passed 22/22 PowerShell 5.1 tests and independently matched all 14 documents in the combined source set. Artifact 15696673899 / ZIP SHA-256 `9e013f772f71bce6ceb7db7f1bfa072f32eac0b20c8e6a398ea444aad6307be3`. Raw PDFs were held in memory only. Exact document identities, byte lengths and hashes are in the A3 applicability register.

The code-bearing source-tool head `6b650951e5e295552e186ff030fc78200fe6f213` passed Stage 7A run 47061212959/job 144096896515: R2.6 170/170; R2.7 132/132; encoding 5/5; 77 UTF-8/no-BOM; Stage 7A 23/23; 92 source bindings.

**Next:** A3.2 CPUID/stepping table transcription with exact source anchors and independent review; A3.3 item-level impact classification; A3.4 Intel Specification Update catalog completeness against the declared feature scope. The three documents remain an initial seed set, not exhaustive. No errata adjudication, product SKU selection, vector derivation or corpus freeze is claimed. Then A4 AMD source pin/terms, B schema, C vectors and D immutable corpus; E.3.6.4-ABI in parallel.


## Current progress — E.3.6.3-A3.1 seed byte pins recorded

The three initial Intel Product Specification Update seed documents are byte-pinned. Source run 47061212933/job 144096897121 passed 22/22 PowerShell tests and independently matched exact bytes for all fourteen documents in the combined Intel manifest. The source artifact is 15696673899, SHA-256 `9e013f772f71bce6ceb7db7f1bfa072f32eac0b20c8e6a398ea444aad6307be3`.

The updated A3 register/report and audit test then passed exact-head Stage 7A at `316ecdec33e296d4a302fb5557d8658c96477f5d`: run 47062466293/job 144101108785, R2.6 170/170, R2.7 133/133, encoding 5/5, 78 UTF-8/no-BOM files, Stage 7A 23/23 and 92 evidence bindings. Artifact 15696624521; ZIP digest `9f1eb216b5a169599ea781864de90cad793dfc2f086f9a9a2fd71440bc25405c`; embedded JSON digest `e510d52eb7c8dcf0945009b6d56131eaf5f803bf6c74071643c6106d15c48199`.

Next: A3.2 CPUID/stepping transcription and independent review; A3.3 item-level errata impact; A3.4 catalog coverage. Then A4 AMD per-volume/source-use gate, B schema, C vectors and D corpus release. No CPU SKU selected, no errata item adjudicated, no vectors derived, corpus not frozen.


## Current milestone update — E.3.6.3-A3.2 PASS

A3.2 is complete for the 17 CPUID/stepping identification rows transcribed from the three initial Intel product Specification Update seed PDFs. Each row is bound to the exact A3.1 PDF SHA-256 and printed page. A separate bit-string slicing implementation matched the primary fixed-width mask-and-shift decoder for all eight raw CPUID fields and normalized family/model on all 17 rows.

Exact-head Windows qualification: commit `a6916aab5b6192e81ccf9b8ff58942446bfe3e91`, tree `608cf05755b5fbbd6099c63d3c02f68a4bd105a1`, Stage 7A run 47065371673/job 144110887670 SUCCESS. R2.6 170/170; R2.7.1–R2.7.8 137/137; encoding 5/5; 80 UTF-8/no-BOM files; Stage7A 23/23; 96 evidence-bound inputs. Artifact 15698684974; ZIP SHA-256 `ed5bb08593db3af986b4a65af67e135b8d7c86b3874bdb2d1f09df3516e63314`; embedded JSON 31,249 bytes, SHA-256 `305d2567be6e8c466e74c03ecbc0ac998ac9a85ccf286cd1abbe7bdebac0f0e2`.

This qualifies transcription and a second, dissimilar algorithmic bitfield calculation only. No second human reviewer is claimed; no product SKU is selected; no erratum impact is adjudicated; no vector or corpus is created.

**Immediate next milestone: E.3.6.3-A3.3 — Item-Level Intel Errata/Clarification/Decode-Impact Adjudication.** It must inventory applicable errata/clarifications from the pinned updates, classify each item using the closed A3 taxonomy, bind the exact source document/hash/page/identifier and affected product/stepping, and map any potential decode/feature effect back to the governing SDM section. Any unresolved potential decoder impact blocks the affected scope. Then A3.4 catalog coverage, A4 AMD source disposition, B schema, C vectors, D corpus. E.3.6.4-ABI runs in parallel.


## Current engineering milestone — E.3.6.3-A3.3 — 2026-12-03

A3's authoritative sequence is A3.0 applicability contract → A3.1 three seed PDF byte pins → A3.2 17-row CPUID/stepping transcription → A3.3 targeted item-level errata/clarification/decode-impact adjudication → A3.4 full Intel Specification Update catalog reconciliation. A3.2's dissimilar algorithmic recomputation passed 17/17; no second human review is claimed.

A3.3 adjudicates a bounded set of 16 candidates bound to exact byte-pinned Intel PDFs and printed pages. Disposition: 11 PRODUCT_EXECUTION_ERRATUM and 5 NO_DECODER_IMPACT, zero unresolved within the selected 16. Crucially, ADL004/MTL084/ARL079 product-specific missing-#UD anomalies do not override CPUID feature gating; absence of #UD is not a feature-enable signal. ADL015/017/018/039 exception-order behavior does not change the 15-byte instruction maximum or DPRB request-span protections. PMU and TLB topology issues remain outside the decode oracle.

The ledger/report intentionally do not claim a full review of every erratum in the three documents or of the complete Intel Product Specification Update catalog. A3.4 remains mandatory. No target SKU is selected, no vectors are derived and the corpus is not frozen.

Next: A3.4 full catalog/revision/item reconciliation; A4 AMD APM per-volume byte pin and source-use disposition (or explicit scope deferral); B closed vector schema; C exact-source vector derivation and independent check; D immutable evidence-qualified corpus. E.3.6.4-ABI runs in parallel. Native Decoder A/B and physical-read execution remain blocked on the corpus and ABI prerequisites.


## A3.3 final exact-head Windows qualification — 2026-12-03

The A3.3 ledger/report and regression suite passed on exact branch head `d4264d033bbe28faffb1901a0309e3b2b0170f5e`, tree `984a55d3d091cf4b7c2523f01c6b1f833d427953`: Windows Stage 7A push run **47069429403** / job **144124729807** SUCCESS. R2.6 170/170; R2.7 144/144; encoding 5/5; repository scan 81/81; Stage 7A 23/23; 98 evidence-bound inputs. Artifact 15701211357, ZIP SHA-256 `5a80dd484e48f54678d91197560832e4d2f0660314b7f46f32fa0758a451ae7f`; embedded JSON SHA-256 `c1e7b506ef33d8d48d377deae8b8a2f6cb295437991608ac96fe6df2ae5c756a`. Both digests were independently recomputed.

The initial A3.3 attempt 47069255394 remains retained as historical FAILED evidence; two assertion/metadata synchronization defects were fixed on the final head. No same-head PR event confirmation is claimed. No owner approval is required or claimed.

**Next:** A3.4 full Intel Specification Update catalog coverage and remaining-item reconciliation; then A4 AMD APM per-volume bytes/source-use disposition (or explicit deferral), B schema, C source-derived vectors and D immutable evidence-qualified corpus. E.3.6.4-ABI continues in parallel. No SKU selected, vector derived or corpus frozen.


## Final A3.3 documentation-bearing exact-head qualification — 2026-12-03

The final A3.3 ledger/report and AI plan/session/issue register are committed at `04c89f810a5eb2097c97bdfd8b4d51f91b263bf5`, tree `163ccef4d8ba064d665872799bd488f5705b9c9c`. Windows Stage 7A push run **47070123904** / job **144127096382** completed SUCCESS: R2.6 170/170, R2.7.1–R2.7.8 144/144, encoding 5/5, repository 81/81 UTF-8/no-BOM, Stage 7A 23/23, and 98 exact-head evidence bindings. Artifact 15701361914: ZIP SHA-256 `98a069e348d14044cd0b0d5286ed032702b55f02bff576294133bb8cd4b8f805`; embedded JSON SHA-256 `6e7fedb188592b218b3ffdab0c211abd30a19e67e982984ee1ddc64ca57a7194`. Both hashes were independently recomputed. This is a push-run qualification; no same-head pull_request event confirmation is claimed.

The 16-item A3.3 candidate set is adjudicated, but A3.4 full Intel product-update catalog/item reconciliation remains the immediate next milestone. AMD APM source terms, B/C/D corpus milestones and E.3.6.4-ABI remain pending.


## Current Intel A3.4 progress — 2026-12-03

**E.3.6.3-A3.4.0 is exact-head Windows-qualified as a source-census snapshot, not as full Intel EDC closure.** It pins the discovery input by Intel Git commit/blob and deterministically enumerates its Specification Update references.

Current census facts: 43 release-note sections, 35 unique numeric linked document IDs, 3 already byte-pinned initial seeds, 32 not yet byte-pinned, 11 legacy Intel product-update URLs and one title-only/unlinked “Intel Core Series 2 Processors with P-cores” reference. The newest release section 20261110 contains nine linked document IDs. This release-note snapshot is only a secondary discovery index; it is not the entire Intel EDC catalog.

Exact A3.4.0 code-bearing head `ca1bdfc9650a9c5e052253074e022a4bfb06f7c7`, tree `e7d425f97a69324e1481bfeaccaf6764a1d5dffa`; Windows Stage 7A push run 47076622858/job 144149440717 SUCCESS; R2.6 170/170; R2.7.1–R2.7.9 151/151; encoding 5/5; repository 83/83; Stage 7A 23/23; source binding 101 inputs. Artifact 15704710855; ZIP SHA-256 `e021f9fa5a6c3d7548f1fff89f867a7f94726c1686d3538114f10ea85c4b741f`; embedded JSON SHA-256 `19f353724d9e105060af5f78713a3e7c431c67e097cfe7eb6df24f277ecfa5c5`. Both hashes independently recomputed.

**Next engineering gates:**
1. **A3.4.1** — independently pin exact raw bytes for the 32 remaining numeric IDs using separate retrieval implementations; include HTTP status/content type, PDF structural checks, exact byte count/SHA256, no raw PDFs persisted/uploaded.
2. **A3.4.2** — resolve the 11 legacy URL references and one title-only Core Series 2 P-core reference to official current document IDs/revisions, or retain explicit blockers.
3. **A3.4.3** — reconcile against the authoritative Intel EDC Datasheets and Specification Updates catalog; list families/doc IDs absent from the release-note snapshot and resolve supersession/revision chains.
4. **A3.4.4** — produce a full per-document erratum/clarification/spec-change inventory with page/table/status/product/stepping/normative section anchors.
5. **A3.4.5** — reconcile the 16 targeted A3.3 classifications against current revisions and adjudicate all mandatory items, with unresolved potential decoder impact fail-closing the affected scope.
6. **A3.4.6** — exact evidence-qualified Intel A3 closure.
7. Parallel **A4** AMD APM per-volume pinning/source-use disposition and **E.3.6.4-ABI** Sharnou-owned 64-bit pointer/length ABI proof. B/C/D remains gated.

No selected CPU SKU, no vector, no frozen corpus and no native Decoder A/B or physical-read pass are claimed.


## Current milestone state — A3.4.1 complete as an evidence-capture gate; source set PARTIAL — 2026-12-03

The evidence-only gate remains controlling; no personal approval is required or claimed.

A3.4.1 repaired the source acquisition pipeline and created a complete 46-row metadata ledger. The Windows source workflow run 47084755208/job 144177705281 passed its 34-test PowerShell 5.1 regression/parser suite, acquired every candidate or retained a typed blocker, and independently re-fetched all successfully acquired documents with a second .NET transport.

The source universe remains **PARTIAL**:
- All 10 Intel SDM volumes and the 252046-085 Documentation Changes PDF are pinned.
- The three A3.1 seeds 682436-041, 792254-026 and 834774-025 remain pinned.
- Twelve additional numeric Intel Specification Update candidates have new exact byte identities.
- **26/46** total rows are pinned and independently re-fetched.
- **20/46** rows remain BLOCKED_HTTP_403 with null byte length/SHA-256. Candidate 631123 is additionally classified Intel Confidential; do not bypass access restrictions.
- No revisions/dates for the 12 newly pinned PDFs are treated as verified until the exact PDF covers/revision histories are inspected.
- Manifest artifact 15708032049, ZIP SHA-256 `a9617b9e450630c0a56d67bd45dc118192df51171913e1be89bae643bbb1ed9c`; manifest JSON SHA `468d74423760f03cf0875a2dfa99f276d7e87a9e7635541d9b71f17c7b38a697`; independent verification JSON SHA `c278e0bc64b4a75fff057c741069b7b1456a32270b6906fe5622194f83fa4784`. Raw PDFs were not retained or uploaded.
- Stage7A exact code-head run 47084754907/job 144177703026 succeeded: R2.6 170, R2.7.1–R2.7.9 151, encoding 5, 83 UTF-8/no-BOM files, Stage7A 23, evidence binding 101. Artifact 15707757804, ZIP SHA `0379d0cfa2b6b61c04d5b5137a497fc094115c8d9b69ffacf07d3a9736ada43f`; JSON SHA `a177c7ce2f55443c44e728fde57498dd7359ef79c1aefcd7ab16deb221d3e74a`. This is a push-run qualification; no same-head PR event is claimed.
- Historical failure runs 47084242691, 47084384082 and 47084521155 are preserved.

**Next dependency sequence:** A3.4.1-B cover/revision audit for 12 new pins → A3.4.1-C route-resolution/typed blockers for 20 failed candidate IDs → A3.4.2 resolve 11 legacy URLs + title-only Core Series 2 P-core → A3.4.3 compare against the authoritative Intel EDC catalog → A3.4.4 per-document errata/change/clarification inventory → A3.4.5 full current-revision item adjudication → A3.4.6 Intel evidence closure. A4 AMD per-volume identities/use-terms (or scope deferral) and E.3.6.4-ABI continue in parallel.

No vectors are derived and the corpus is not frozen. Decoder A/B and native physical-read qualification remain blocked on the corpus and ABI prerequisites.


## A3.4.1 report/register final exact-head qualification — 2026-12-03

The report, R3 source register and AI state/plan/issue records at HEAD `928812c0f295252b761d139be7ba16a194071d64`, tree `c3d941a6141d46133a7fc33456862d3d7a3cd8fc`, passed Windows Stage 7A push run 47086337893/job 144183296595. R2.6 170/170; R2.7.1–R2.7.9 153/153; encoding 5/5; repository 84/84 UTF-8/no-BOM; Stage7A 23/23; exact-head binding 102 inputs. Artifact 15709681055: ZIP SHA-256 `ebc38ebcdb8b164fc7aaa129848be9d036de96cc913f059fb12240003801dff2`; embedded JSON SHA-256 `506ab4362d8a19531c03f93f6afea2cecc6db09d0b5bd907c773d14ab0ada2ad`. Both hashes independently recomputed and embedded HEAD/tree/status match. Push run only; no same-head PR event claim.

The source universe is still PARTIAL (26/46 pinned, 20/46 blocked). Next: B cover/revision audit for the 12 new pins, C route resolution/typed blockers for 20 blocked, A3.4.2 legacy/title-only reconciliation, A3.4.3 authoritative EDC catalog completeness, A3.4.4 item inventory, A3.4.5 impact adjudication, A3.4.6 closure. A4 and ABI continue in parallel.


## 2026-12-03 — Reverse Engineering evidence-only continuation

R3 supersedes the former owner-disposition prerequisite. Technical acceptance must be derived from exact source identities, reproducible tests and independently inspectable evidence; no owner-attestation event is synthesized.

### A3.4.1-C route investigation

The pinned Windows route workflow `47105806491` completed successfully on source head `d9e63fee5750f4cc25394a831423c03c0e634eb1`. Its job ran 23/23 route-resolver tests and produced artifact `15720895110` (4,471 bytes; SHA-256 `bbbc503b33c26d0eb8191887b588e7847a5d9ecf25e2315b5703c6841b93c85e`). The workflow log reports 9 independently verified public pages, 4 independent PDF byte matches, 5 pages with no exposed PDF endpoint, one unpinned direct-PDF candidate, 9 IDs without a confirmed public page and confidential hard block 631123. This is route discovery evidence, not a complete source-set PASS.

### A3.4.1-D — Route Evidence Integration Audit

The D implementation is now present in `Tools/E3_6_3_Audit` with an exact artifact downloader, reconciliation overlay, report writer, mutation tests and a dedicated Windows workflow. It verifies the prior artifact's exact ID/run/name/size/digest, does not forward credentials to storage redirects, enforces approved Intel HTTPS hosts, binds the 20 previously blocked IDs exactly once, and leaves the canonical register unchanged. Four PDF identities remain provisional because their cover/revision and errata applicability are not yet adjudicated.

**Status:** IMPLEMENTATION GENERATED; WINDOWS EXACT-HEAD QUALIFICATION PENDING. A source workflow PASS will qualify only the audit tooling and the integrity of this route artifact, not complete Intel coverage.

### Continuing dependencies

1. A3.4.2 legacy URL reconciliation.
2. A3.4.3 authoritative Intel EDC catalog completeness.
3. A3.4.4–A3.4.5 errata inventory and item-level decoder-impact adjudication.
4. A3.4.6 closure of the declared Intel public-source scope.
5. A4 AMD APM per-volume byte identities and source-use assessment; otherwise formally defer AMD-derived corpus scope.
6. E.3.6.3-B closed vector schema; E.3.6.3-C specification-derived expected vectors; E.3.6.3-D immutable evidence-qualified corpus.
7. E.3.6.4-ABI native 64-bit pointer/length ABI proof, followed by independent Decoder A/B and DPRB physical-read qualification.

No decoder implementation, corpus freeze, PE-verifier promotion, RE-5, default-branch update or merge is authorized by this documentation/audit increment.


## 2026-12-03 — A3.4.1-D qualification and next source-reconciliation increment

A3.4.1-D is **QUALIFIED** on exact head `5f6c5612d0b097d7ee775ef0558413870cbe2597`, Windows run `47113954401` / job `144279790103`. The suite passed 24/24; the pinned A3.4.1-C artifact 15720895110 was independently downloaded and ZIP-hash checked (4,471 bytes; SHA-256 `bbbc503b33c26d0eb8191887b588e7847a5d9ecf25e2315b5703c6841b93c85e`). The ten route candidates reconcile to 9 public HTML pages, 4 independent PDF byte matches, 5 page-only records, one unpinned historical direct-PDF record, 9 candidates without a public page route and confidential hard block 631123. The immutable reconciliation output is artifact 15722398361 (1,752 bytes; SHA-256 `4e866b49bb38a75b4ce53e006c06bc6331aa5eda0e7bf6122455931400bff1d3`).

This qualifies the audit tooling and route-artifact integrity. It does **not** promote four PDFs into the canonical source register: their cover/revision identity and errata applicability still need adjudication. The canonical register remains 26/46 overall documents and 15/35 numeric Specification Update candidates byte-pinned, with 20 candidates blocked. The overall Intel set is PARTIAL.

Same-head Windows Stage 7A run `47113954515` passed R2.6 170, R2.7.1–R2.7.10 158, Stage 7A 23/23 and evidence binding 109 tracked inputs.

**Next:** E.3.6.3-A3.4.2 — reconcile the 11 legacy product-update URLs and title-only Core Series 2 P-core reference. For each source, resolve an exact official document ID/revision and URL or retain a typed unresolved record. Then complete A3.4.3 authoritative Intel EDC catalog comparison, A3.4.4 item inventory, A3.4.5 decoder-impact adjudication and A3.4.6 declared-scope closure. AMD remains a separate A4 source-identity/use-terms gate. R3 evidence-only governance supersedes the historical owner-acceptance prerequisite; never synthesize OWNER_ACCEPTED.


## A3.4.2-B — Legacy Intel PDF byte acquisition (implementation generated; qualification pending)

Five candidate documents with explicitly identified official PDF routes are inventoried: 714071, 334663, 730694, 332317 and 338014. The workflow uses two distinct .NET transports, manual HTTPS redirect checks against Intel hosts, a bounded in-memory PDF read, PDF header/EOF validation and independent exact-byte SHA-256 comparison. It uploads only JSON metadata, never PDF bytes. The canonical source register remains unchanged.

The output binds the exact checkout commit and workflow run. Each record keeps source-use permission, current revision, errata and processor applicability unadjudicated. A separate corpus eligibility predicate requires all of those gates; a SHA-256 alone is insufficient. Current qualification status remains PENDING until the complete latest-head Windows run passes 34 candidate/PDF-guard tests, 18 evidence-manifest adversarial tests, actual five-row acquisition, exact head/run validation and artifact upload.

### Subsequent A3.4.2 work

A3.4.2 discovery crosswalk now accounts for 11 legacy marketing/document URLs and one unlinked Core Series 2 P-core reference. It identifies 12 distinct document IDs; two already correspond to canonical source pins (336345 and 337346), leaving ten distinct IDs requiring new byte-pin and/or revision evidence. This is a crosswalk count, not an acquisition success count. The 10th Gen 341079/615213 ambiguity remains unresolved, and no legacy URL redirect was directly captured.

Next: qualify A3.4.2-B; then A3.4.2-C resolve the 10th Gen alias without merging document IDs; A3.4.2-D resolve or formally defer the Core Series 2 P-core Specification Update identity. A3.4.3–A3.4.6 remain required for Intel catalog/errata closure. AMD source rights remain a separate gate.


## A3.4.2-B — exact-head source acquisition result

The tooling passed the Windows candidate/PDF guard suite **34/34** and produced a hash-bound metadata-only artifact for five explicit official Intel PDF URLs. Both independent transports returned HTTP 403 for every candidate: 714071, 334663, 730694, 332317 and 338014. The resulting source set is correctly **PARTIAL (0/5 pinned, 5/5 blocked)**. This qualifies the acquisition mechanism and blocker manifest; it does not qualify the underlying source documents or authorize bypass of Intel access controls.

The test workflow is being hardened so that the evidence-manifest adversarial suite (18 cases) is independently visible in its own Actions step. The synthetic one-pin test fixture is being corrected to include its required PDF content-type fields.

## A3.4.2-C — 10th Gen content ID alias correction

The official public EDC page for 10th Generation Intel Core Specification Update identifies document **341079**, version **023**, date **2026-04-01**, classification **Public**. The historical Intel content-details identifier 615213 links to a legacy download route whose file name is 615213_013.pdf; independent bibliographic evidence cites that route as document 341079-013. The crosswalk now retains 615213 as a historical content-delivery alias for document 341079 instead of counting it as a second publication ID.

This resolves the duplicate-publication accounting error, but does not pin either 341079's current PDF bytes or the historical 615213 revision bytes. The separate legacy marketing URL redirect was not observed. Crosswalk count is now 11 distinct publication IDs, 2 existing pins and 9 requiring new byte/revision evidence.

Next: qualify A3.4.2-C and the two explicit A3.4.2-B Windows test stages; A3.4.2-D remains a formal unresolved identity investigation for Core Series 2 P-cores; then A3.4.3 catalog completeness.


## 2026-12-03 — Qualified source tooling and remaining corpus prerequisites

A3.4.2-C is qualified on exact commit `71cd0813796e030e08f6c7bdfca800d4a1782ced` (run `47129388790`): 32/32 tests. The crosswalk has 11 distinct publication IDs after treating 615213 as a legacy delivery alias of current publication 341079, version 023 dated 2026-04-01. There are two existing canonical byte pins and nine publication IDs requiring new byte/revision evidence; the Xeon E5 candidate 330785 remains provisional, and Core Series 2 P-cores remain unlinked.

A3.4.2-B and Stage 7A passed on exact head `1ca2eef7f984411daa691c2483e63a9c3eb9a46b`:
- A3.4.2-B run `47129470794`: 34/34 candidate/PDF guard tests; 18/18 evidence-manifest mutation tests; five actual dual-transport acquisition outcomes; exact-head/run evidence validation; artifact upload.
- All five PDFs returned HTTP 403 via both independent transports. The correct aggregate is PARTIAL, 0/5 byte-pinned, 5/5 blocked; do not bypass or relabel access denial as pin success.
- Stage 7A run `47129470604`: R2.6 170, R2.7.1–R2.7.10 158, Stage 7A 23/23, evidence binding 114 files.

The current AMD reference snapshot is stale: APM Vol1 now has a discovered 3.25 (May 2026) candidate, Vol2 3.46 (Oct 2026), Vol3 3.39 (Oct 2026), Vol4 3.27 (July 2026), and Vol5 3.16 (Nov 2021). The earlier 3.24/3.44/3.37 references must not be treated as current without comparison. A4 must repin exact current official bytes and revision histories before vectors use AMD-derived rules.

Next: A3.4.2-D P-core identity audit and A4 AMD current-revision source acquisition (metadata-first, byte-pin only after independently matched actual downloads). A3.4.3 still requires a true Intel EDC catalog comparison; A3.4.4–A3.4.6 must adjudicate complete source items, not only 16 targeted errata candidates. Corpus remains frozen=false. Native Decoder A/B have not started; the native pointer ABI and physical-read guard-page tests remain not qualified.


## A4 — AMD APM per-volume byte-pin qualification (2026-12-03)

Exact-head Windows run `47133167649` on `142a8c4b20ec268ce50835022c5fe3ede9b9bd89` passed:
- 31/31 source/revision/PDF guard tests.
- 15/15 evidence-manifest adversarial tests.
- Dual independent retrieval of current official-page-verified Vol2 and Vol3.
- Exact source-head/run evidence binding and metadata-only artifact upload.

**Vol2 / 24593 Rev3.46 (2026-10-28):** 15,813,681 bytes; SHA-256 `e4130d5aa26227b6a116d75af9e0f6e5adb4c034ff0d49a3c0fe73c3f49794cf`. HttpClient and HttpWebRequest both returned HTTP 200 and identical length/hash.

**Vol3 / 24594 Rev3.39 (2026-10-28):** 16,226,519 bytes; SHA-256 `b598514b19f204d973040d9867a7ffc48c949009a8b3dc86b20c9188e721ee45`. Both independent transports returned HTTP 200 and identical length/hash.

Metadata-only evidence artifact: `15739715735`, 1,512-byte ZIP, SHA-256 `730c9623f5ff80ee9cfab72984b0b384ec30808a32cf13d0edfa66f60bedd3d1`; internal JSON entry 6,113 bytes, SHA-256 `09ac9995a66e0576a82d53beb5928253c3626747ce548aabcb0f058610fdbe48`. Raw PDFs were not persisted or uploaded.

This is a per-volume exact-byte qualification, not rights or corpus authorization. Vol1 Rev3.25 and Vol4 Rev3.27 are secondary-only candidate revisions pending official AMD document records. Vol5 Rev3.16 is marked "AMD Confidential - Distribution with NDA" and remains excluded. AMD source-use permission for the two byte-pinned manuals remains NOT_ADJUDICATED. A4 overall remains PARTIAL; no AMD corpus vector is authorized.

### Remaining E.3.6.3 source gates

A3.4.3 must compare declared Intel product/ISA scope with the full authoritative Intel EDC catalog. A3.4.4–A3.4.6 must close per-document errata/change inventory, affected product/stepping applicability and decoder impact. A4 must resolve Vol1/Vol4 official latest revisions, source-use permission and Vol5 access/use scope (or formally exclude affected decoder families). Then the closed vector schema, specification-derived corpus, native 64-bit pointer ABI, two independent decoders, PE analysis integration and physical-read boundary tests remain sequential gates.


## 2026-12-03 — E.3.6.3 verified continuation

### Qualified engineering increments

- **A3.4.4:** exact-head Windows run `47156490622` at `0abe9f36105b360334613ce0add3ad1842582b72`, 60/60 tests. It preserves the full 103-row 835486 Rev017US summary (102 active, one Removed) and 15 anchored targeted detail screens. 87 active summary items remain unadjudicated; 835486 source PDF byte identity and exact stepping map are still missing. The 15 screens are provisional public-HTML interpretations, not source-byte or stepping qualification.
- **Stage 7A / cross-artifact regression:** same-head run `47156490639` passed R2.6 170, R2.7.1–R2.7.10 158, Stage 7A 23/23, encoding check 132 files and exact-head R2.7.10 evidence binding for 120 tracked files. Evidence artifact 15751946168 (11,866 bytes; SHA-256 `8fcd03f32704dce8a32d25a037aeb3f274bb309d57c4f6719dc3d3490d674fd2`).
- **B vector contract:** 35/35 on head `20d99f3a58e2fc0b0e03656f825ea8694b1f6b84`, run 47153802338. It verifies schema and vector envelopes only; it invents no normative instruction vectors.
- **C independent derivation/release gate:** 13/13 on head `09eb1974d8423155544c3ced5ad3fa83d2728775`, run 47154910788. It requires two independent derivations, exact source-anchor bindings, source-use/revision/errata/applicability/conflict gates, and an independent reviewer. The existing corpus remains empty and NOT_FROZEN.

### Source coverage and evidence gaps that remain hard blockers

1. Intel numeric candidates: 15/35 byte-pinned; 20 remain blocked. A3.4.2-B tooling is qualified (run 47129470794) but 5/5 selected legacy PDF requests returned HTTP 403 on both transports. Artifact 15735001889 is metadata-only evidence (1,896 bytes; SHA-256 `270a0ebe9d3361c5e76735cb89a6b9ad74bde72f886ede27f23d0c33ae456a7a`). Never bypass the access restriction or promote a 403 response to a source pin.
2. Intel total source inventory: 26/46 byte-pinned overall. A3.4.3 metadata reconciliation passed 45/45 but captured 12 public EDC metadata records for 35 candidates; 631123 remains confidential and 20 candidate IDs are blocked. The evidence does not establish complete catalog export/pagination.
3. A3.4.2-C reconciles 615213 as a delivery alias to 341079 but does not claim the legacy marketing redirect was directly observed. A3.4.2-D correctly leaves Core Series 2 with P-cores DEFERRED: no document ID, PDF, revision or hash is established.
4. A3.4.4 has 15 targeted detail screens, not a complete item-level inventory. GNR11/20/61/62/70/71/76/77/78/83/90/96/99/102/103 are recorded as product/execution/trace/MSR/CET behaviors with no generic decode-validity or length change. The other 87 active rows and exact stepping maps remain open.
5. AMD A4 independently pins Vol2 24593 Rev3.46 and Vol3 24594 Rev3.39. Vol1's official revision remains 3.24 (3.25 secondary-only); Vol4's official revision remains 3.26 (3.27 secondary-only); Vol5 is NDA-restricted. Source-use permission for Vol2/Vol3 remains NOT_ADJUDICATED. No AMD-derived corpus use is permitted by this status.
6. The native ABI qualification remains limited to the internal pointer/length convention. Full external C ABI, stack argument and unwind interoperability still require separate exact tests.

### Next gate sequence

A3.4.5: item-level change/errata/clarification applicability, anchored only to verified document revisions and affected steppings. A3.4.6: close declared Intel source scope or produce explicit DEFER/EXCLUDE rows where official access is unavailable. A4: adjudicate source-use permission for AMD volumes or formally narrow supported vendor scope. Only then may C receive normative, rights-cleared source packages and independently derived expected results; the corpus must pass a separate freeze review. After that: full native ABI, independent Decoder A/B implementation, differential/fuzz qualification, and DPRB hardware-watchpoint/guard-page proof. Native decoder implementation is not authorized by a passing schema/verifier test alone.


## 2026-12-03 — A3.4.6-A source-use gate qualified

A3.4.6-A is **QUALIFIED** on exact source commit `5c37b8235c9c6fd2920442de8b014782cb13fc02`, Windows run `47166694924` / job `144468625874`, 20/20 assertions. It independently cross-binds the ten Intel SDM 093 volume identities to the canonical source register and checks the A4 AMD evidence for Volumes 2 and 3. It keeps source-use permission and corpus distribution explicitly NOT_ADJUDICATED/NOT_CLEARED; it does not infer legal permission.

A same-head Stage 7A run on resulting session head `7608cfccf36f5a2257a77da92a72c5f813dd97ab` passed R2.6 170, R2.7.1–R2.7.10 158, Stage 7A 23/23, UTF-8 validation 135 files and evidence binding 122 inputs. Run `47166694946`; artifact `15754239829` (12,040 bytes; SHA-256 `6268d2a42aa70cedfe07a90358e52414cf3bb90fe644bb3a4fac93a5c9403bd7`).

### Remaining critical path

1. A3.4.5 — resolve product-component physical stepping and current errata applicability without conflating CPUID signature with die stepping; keep HCC H-step DEFERRED absent a controlling source.
2. A3.4.6-B — close the intended Intel software-implementation and derived-corpus use scope through independently reviewed, document-specific terms; do not infer permission or manufacture owner approval.
3. A3.4.7 — finish the 835486 detailed HTML/PDF/errata scope or formally exclude its unpinned/unresolved portions.
4. E.3.6.3-D — no immutable corpus freeze until all required sources have byte identity, current revision, errata impact, processor applicability and source-use disposition.
5. E.3.6.4-ABI-EXPORTED — implement and qualify an externally callable native x64 decoder ABI and PE export contract; current internal string ABI is not sufficient.
6. E.3.6.4/A and E.3.6.5/B — build Decoder A table-driven and Decoder B independent state-machine implementations only after a source-qualified corpus; no sharing parser/state/opcode semantics.
7. DPRB — run native exact-span, 15-byte, guard-page, read-only and watchpoint qualification against both real exports; a protocol document alone is not execution evidence.

No native Decoder A/B, frozen corpus, AMD support profile, physical-read PASS, PE-verifier promotion, RE-5 or merge is claimed.


## A3.4.6-B - Source-use activity enforcement

The public repository's Intel and AMD source-acquisition workflows are changed to static validation only. The corresponding acquisition scripts hard-stop before module or network initialization. This prevents automatic source collection while the relevant vendor terms remain unresolved.

Intel SDM revision-093 source identity remains accepted as byte identity only. The SDM-specific notice contains a narrow software-implementation statement, but its interaction with the Intel Terms of Use for public/commercial distribution, automated collection and a public derived corpus remains NOT_ADJUDICATED. The Intel terms include clauses addressing automated searches/scripts (4.1.14), data mining/metadata harvesting (4.1.16), and systematic downloads (4.1.17), plus content/document-use terms (6.4 and 8.1).

AMD APM 40332 Rev4.09 has an official notice stating no IP license, restricting unauthorized copying/distribution/other use, and prohibiting reverse engineering/disassembly. Existing Vol2/Vol3 hashes remain historical source-byte identity evidence; AMD APM-derived reverse engineering is excluded from the current scope pending independently established permission or new authoritative terms.

A3.4.6-B adds a machine-readable policy, static fail-closed tests and an exact-head Windows workflow. It does not create vectors, clear source use, freeze the corpus, or authorize native decoders. No owner attestation or personal signature is required.


## A3.4.6-B - Exact-head qualification complete

A3.4.6-B source-use activity enforcement passed on exact head 6e53c1e9e7458c1d3aca788132ca9c8c329e0bc1:
- Intel validation workflow 47173761995: 34/34 candidate/PDF guard tests; 18/18 evidence-manifest tests; 26/26 source-activity tests.
- Source-use workflow 47173762043: 26/26 source-activity tests; 3/3 network-disable tests; A3.4.6-A source identity/use gate 20/20.
- AMD static validation workflow 47173761978: 42/42 revision/PDF guard tests; 15/15 evidence-manifest tests; 26/26 source-activity tests.
All three workflows completed SUCCESS. They made no Intel/AMD document requests and uploaded no new source-acquisition artifacts.

Stage 7A run 47173598334 succeeded on compiler source head 32832452615d81068628c0901e15ca3ab779f345, with R2.6 170, R2.7.1-R2.7.10 158, Stage 7A 23/23, UTF-8/no-BOM checks for 139 files and exact-head R2.7.10 evidence binding for 124 tracked files. Its evidence artifact is 15759795977 (12,201 bytes; SHA-256 61f4a5ca7192931556fbde723960ca2e6d8546f54b87fc0140fcc04a7cc80661). The subsequent commit 6e53c1e... only repaired a test assertion; compiler/runtime sources were unchanged.

### Critical completion boundary

A3.4.6-B closes the automated-source-acquisition safety defect, not the full Reverse Engineering system. Intel public/commercial distribution and the interaction of the SDM-specific notice with general Terms remain DEFERRED. AMD APM-derived reverse engineering remains EXCLUDED pending permission or new authoritative terms. The Intel catalog is not exhaustive, 835486 PDF/HCC stepping gaps remain, 83 active errata summary rows remain title-only/deferred, and no normative vectors or corpus are released. E.3.6.3-C correctly keeps Decoder A/B unauthorized until source, review and corpus gates pass.

A bounded native 64-bit ABI investigation may proceed in a separate evidence-only workstream only if it uses synthetic test fixtures and does not copy or derive from restricted vendor source material. Decoder A/B and DPRB physical-read execution remain blocked.


## E.3.6.4-ABI - Internal Win64 string pointer/length qualification

The exact-head Windows run 47174605094 passed 11/11 on commit 4b7dbc804d344be044d99a7ea471489736647839. The test generated and executed a real Sharnou PE, verified it with SharnouPEVerify, and confirmed runtime values 3, 1, 0, 8, 12, 15. The generated PE was 6,144 bytes with SHA-256 10fea9a934e2fe148a08d3dd11eee2ee51a72987bc708067ce3323368832706e. Metadata evidence artifact 15761025374 is 1,443 bytes with SHA-256 cb444f80e9af50594d0115527599f73995f1adbc5a8e9fd8076a4dd8f863bbff. The evidence contains the generated PE digest but does not upload the executable.

**Qualified scope only:** internal Win64 string pointer/length GP register placement (RCX/RDX, RDX/R8 and R8/R9), 64-bit dereference, typed-parameter validation, four-slot limit, and 32-byte home-space reservation. This is not an exported C ABI or full Windows x64 ABI qualification. Stack parameters, variadic calls, FP/vector registers, exception/unwind and native decoder entry ABI remain separate.

The source-use and corpus release prerequisites remain unchanged. No decoder implementation is authorized while the normative corpus is zero-entry/NOT_FROZEN and source-use remains unresolved.


## E.3.6.4-ABI exact evidence qualification - 2026-12-03

The internal Win64 string pointer/length ABI passed 11/11 on exact code head 4b7dbc804d344be044d99a7ea471489736647839 in run 47174605094. The test compiled a real Sharnou-generated PE, validated it with SharnouPEVerify, executed it, and confirmed runtime output 3,1,0,8,12,15. Generated PE identity: 6,144 bytes; SHA-256 10fea9a934e2fe148a08d3dd11eee2ee51a72987bc708067ce3323368832706e. Metadata artifact 15761025374 is 1,443 bytes, SHA-256 cb444f80e9af50594d0115527599f73995f1adbc5a8e9fd8076a4dd8f863bbff.

Stage 7A run 47174604981 on the same code head passed R2.6 170, R2.7.1-R2.7.10 158, Stage 7A 23/23 and R2.7.10 evidence binding for 124 tracked files. Evidence artifact 15759726815: 12,205 bytes, SHA-256 9a0ddaab2e13eaf7c09ae7318831e034dd30270b49490969d07ab454b2fa0807.

The ABI pass is explicitly limited to internal Win64 string pointer/length pairs in the three tested register placements, pointer dereference, typed-parameter diagnostics, four-GP-slot limit and 32-byte home-space reservation. It does not prove public/exported C ABI, fifth/stack args, varargs, FP/vector registers, exception/unwind interop or native decoder ABI.

## Remaining engineering critical path

1. Resolve Intel SDM implementation/distribution scope; no source-use permission is inferred from byte hashes.
2. Complete non-automated Intel EDC completeness, PDF/current revision identity, 835486 PDF and HCC stepping applicability, and errata impact. Automated acquisition stays disabled.
3. Keep AMD APM-derived reverse engineering excluded pending new authoritative terms or genuine authority-issued permission.
4. Only after a valid source scope can be established, independently derive/review and freeze the normative corpus.
5. Implement and separately qualify Decoder A and Decoder B with the native exported ABI and DPRB guard-page physical-read tests.
6. Extend ABI testing for external function entrypoints, stack parameters, varargs, FP/vector args and exception/unwind interoperability where required.

The project is not complete while these requirements remain open. No owner attestation is part of this gate.


## Current-head validation - 2026-12-03

The latest current branch head `c826cb78c0521ed248ee8e5e866ec6f0f0b5886d` passed Stage 7A Windows run `47175142303`: R2.6 170, R2.7.1-R2.7.10 158, Stage 7A 23/23, exact evidence binding 124 tracked inputs. Artifact `15759902079`, 12,201 bytes, SHA-256 `3b73866021c18d7cff74d097d9e4c0f607e1a164857c561d331e05934cca1e0e`.

The internal Win64 String pointer/length ABI was repeated at `47174929945` / job `144498059907` and passed 11/11. The compiler, verifier and ABI test source hashes were unchanged from the previously qualified code head. Artifact `15758244976`: 1,442 bytes, SHA-256 `12ffe85d410f21c3f79f82d1e1543aaea3fa260d7344003a042bc4aa8a7baeb9`.

The source-use safety gate and static-only Intel/AMD source workflows remain qualified. These outcomes do not close vendor source-use scope, Intel catalog/errata or product stepping, public corpus eligibility, external C ABI/stack/unwind, Decoder A/B or DPRB.

### Remaining blockers

- Intel SDM narrow software implementation notice versus general Terms for public/commercial distribution and a public derived corpus: DEFERRED, not legally resolved.
- Intel catalog completeness, product-update current PDF/revision, 835486 PDF, HCC H-stepping applicability, and 83 title-only/deferred errata summaries: OPEN/DEFERRED.
- AMD APM-derived reverse engineering: EXCLUDED under the observed 40332 Rev4.09 notice unless new authoritative terms or verified permission changes that scope.
- Corpus: zero vectors, NOT_FROZEN, source scope PARTIAL, source use NOT_ADJUDICATED.
- Decoder A/B: NOT IMPLEMENTED; no physical-read boundary test has run.
- Internal ABI pass does not qualify exported C ABI, stack arguments, varargs, floating/vector arguments, exception/unwind interoperability.


## Latest full regression snapshot - 2026-12-03

Stage 7A run `47175817713` on head `6c8a717c7e80868a472e01f4e0790e0ff2e39ac1` passed: R2.6 170, R2.7.1-R2.7.10 158, native control-flow 23/23, UTF-8/no-BOM 139 files and exact-head R2.7.10 evidence binding for 124 tracked inputs. Artifact `15760203308` (12,201 bytes; SHA-256 `3b43c490d7c5cc1f8265329a5263b5a92b91db644a0119aaa1b89a99bf68c606`).

This preserves the compiler regression baseline after the source-activity and ABI documentation updates. It does not change the Reverse Engineering completion gates: corpus is empty/unfrozen, Decoder A/B are absent, Intel source-use/catalog/errata gates remain deferred, AMD APM-derived work is excluded, and DPRB physical-read qualification has not run.


## 2026-12-03 - Exact-head regression and next native ABI gate

The latest exact tested PR head before this plan refresh is `823b6b5efa8b9f65f556dadeda4951e9f0b99a79`. Windows Stage 7A run `47176175099` / job `144502523471` passed on that exact head: R2.6 170/170; R2.7.1-R2.7.10 158/158; Stage 7A 23/23; source encoding 139/139; evidence binding 124 tracked inputs. Artifact `15761780692` is 12,205 bytes with SHA-256 `252c2124f5328cccb1eea5f685ea24d1d57adecf812bcb359d3f66a2019c1b34`.

### E.3.6.4-EXPORTED — specification added; implementation NOT STARTED

See [E.3.6.4-EXPORTED Native Decoder ABI and DLL Qualification](H4.0-E.3.6.4-EXPORTED-Native-Decoder-ABI-and-DLL-Qualification.md).

The existing Sharnou compiler emits an executable PE profile and the PE verifier accepts that EXE profile; there is no exported native decoder ABI. The internal String pointer/length tests do not prove DLL loading, PE exports, or an externally callable C ABI. The next independent technical increment is a Sharnou-generated PE32+ DLL with explicitly declared exports and a bounded versioned four-GP-slot ABI:

```c
int32_t Sharnou_RE_DecodeA_V1(
    const uint8_t *input, uint32_t input_length,
    uint8_t *output, uint32_t output_capacity
);
```

The initial probe must use synthetic byte fixtures only. Its ABI qualification must not be reported as Decoder A, instruction decoding, a frozen corpus, or DPRB. Implement DLL writing/exports and strict PE verification first; then bounded buffer primitives; then a real PowerShell 5.1 host call through in-box interop; finally exact-head evidence. Preserve the existing EXE behavior and regression suite.

### Independent normative-source and corpus blocker

The Intel SDM notice provides a narrow software-implementation statement for execution on referenced Intel products, but the Intel website Terms separately restrict automated access/mining/systematic downloads and document use beyond non-commercial personal use. The project has not adjudicated how those provisions apply to public/commercial software and a derived public corpus. AMD APM-derived RE remains excluded under the recorded 40332 Rev4.09 notice unless authoritative permission or new controlling terms change that status. Do not infer permission from source-byte hashes, public availability, or a successful HTTP response. Keep acquisition workflows hard-disabled.

No derived vectors or corpus freeze can occur until each source's exact official identity/current revision, section/page anchor, errata impact, processor applicability and permitted use/distribution scope are adjudicated. Once the corpus is legitimate and frozen, Decoder A and B must be implemented independently and each must pass differential/fuzz qualification. DPRB-PROTOCOL-2 must then execute against both real decoder exports; the protocol document alone is not physical-read evidence.

**System status:** Reverse Engineering remains INCOMPLETE. No personal owner attestation or signature is a technical gate. PR #128 remains OPEN / DRAFT / UNMERGED.


## 2026-12-03 — E.3.6.4-EXPORTED-1 qualified on exact-head Windows evidence

**Status: QUALIFIED — PE32+ DLL writer, deterministic export tables and strict separate DLL verifier profile.** This does not claim an externally invoked ABI or decoder implementation.

Exact tested head: `bc2c7d8391b9c471c86ed210f3ba8a9b625cfeba`.

- Stage 7A [run 47185628480](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47185628480), job 144536675005: SUCCESS. R2.6 170/170; R2.7.1–R2.7.10 158/158; Stage 7A 23/23; encoding 142/142; exact evidence binding 124 tracked inputs.
- DLL profile [run 47185628492](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47185628492), job 144536793002: SUCCESS. DLL/export adversarial tests 26/26; existing internal String ABI 11/11; existing EXE control and Stage 7A 23/23.
- Actual Sharnou-produced PE32+ DLL: 4,096 bytes; SHA-256 `8b7cddc6c301cd8cdc0546d52b6a2b1b117657e753b568bb54ac09a0f48759d0`. Two named exports; five sections; strict verifier PASS; no OS imports in the initial EXPORTED-1 DLL profile.
- DLL artifact [15765194973](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47185628492/artifacts/15765194973): 2,588 bytes; SHA-256 `d47b5fba773809f91df4341f3efe1d469ecabd6810f72f69b9af649ce67b43ca`.
- Stage 7A evidence artifact [15764617453](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47185628480/artifacts/15764617453): 12,199 bytes; SHA-256 `38f1728cf7e50f419fae897acba78b0e52fa7f757b7c85712f89f45577aa973f`.

The implementation keeps default EXE mode unchanged: the dedicated EXE control fixture still builds, passes the original EXE verifier, and executes with output `17`; the full Stage 7A control-flow suite remains 23/23.

Two historical prequalification failure causes were repaired and preserved: PowerShell interpolation of `$outputLabel:` was invalid, then an adversarial test's out-of-range UInt32 poison constant was incorrectly converted. Final exact-head runs passed all steps; the earlier failed runs remain in history.

### Remaining export/ABI work

EXPORTED-1 does not call the DLL from an external host. `LoadLibraryW`/`GetProcAddress`, native function-pointer invocation, high-address pointer marshalling, re-entrancy and repeated-call tests remain pending. The current DLL fixture is a synthetic string-comparison probe, not an instruction decoder. Safe bounded byte-span intrinsics and their memory-boundary qualification remain separate.

**Next:** E.3.6.4-EXPORTED-4 — PowerShell 5.1 host invocation via in-box .NET interop, without `Add-Type` or a secondary compiler; validate exact Win64 pointer/length mapping, null/zero-length cases, result values, high addresses and re-entrancy. Then finish EXPORTED-2/3/5.

Normative-source blockers remain unchanged: Intel distribution/derived-corpus use NOT_ADJUDICATED; AMD APM-derived RE EXCLUDED; corpus 0/NOT_FROZEN; Decoder A/B NOT IMPLEMENTED; DPRB physical-read proof NOT RUN. Overall Reverse Engineering remains INCOMPLETE. PR #128 remains OPEN / DRAFT / UNMERGED.


## 2026-12-03 — E.3.6.4-EXPORTED-1 through EXPORTED-5 qualified

**Status: QUALIFIED within the synthetic DLL/export/host/span fixture scope.**

Exact tested HEAD: `510517dc642d4d78f6050ca4d5c613a0019e87f3`.

- Stage 7A / cross-artifact run [47189309644](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47189309644), job 144550042583: SUCCESS. R2.6 170/170; R2.7.1–R2.7.10 158/158; Stage 7A 23/23; UTF-8/no-BOM 143/143; exact evidence binding 124 inputs. Artifact 15765648084, 12,195 bytes, SHA-256 `7f6fa5250acfb3f26baaa5006cb95547bc69dd59f67d951f67fcb5b6acfe1ed9`.
- DLL/host run [47189309041](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47189309041), job 144550058079: SUCCESS on the same HEAD. DLL writer/verifier 26/26; native PowerShell 5.1 host, span and PAGE_NOACCESS guard tests 33/33; internal ABI 11/11; EXE control PASS with output `17`; Stage 7A 23/23.
- Built Sharnou DLL: 7,168 bytes; SHA-256 `0455aaa4d42f8497c84fb52d1bf6b0ce972e14e7ccd66811b35090ad429f4bbf`; 13 named exports; strict PE32+ DLL verifier PASS. Artifact 15765637997, 4,390 bytes, SHA-256 `a4c87e988066ad3cff2cde0ca614a9a100a1259e3fb711bdba2ca9661283175e`.

### Qualified capabilities

- Explicit source export declarations with exactly two typed String pointer/length arguments and integer return, mapped to RCX/RDX/R8/R9.
- Sharnou PE32+ DLL writer, IMAGE_FILE_DLL, side-effect-free TRUE entrypoint, deterministic sorted export names/ordinal map and read-only export metadata. Separate strict DLL verifier profile; default EXE writer/verifier behavior preserved.
- Actual Windows host loading with LoadLibraryW/GetProcAddress and managed delegates generated using in-box Reflection.Emit; no Add-Type, external compiler, assembler, linker, package or downloaded toolchain.
- Input/output unmanaged pointers above 4 GiB; exact byte lengths; pointer/length ABI mapping; null, zero-length, negative/out-of-range, offset-15, byte-value, pointer-endpoint overflow, output mutation and deterministic repeated calls.
- Eight concurrent native bounded-span reads.
- Guard-page qualification: real two-page VirtualAlloc region with second page PAGE_NOACCESS. Valid final-accessible-byte reads/writes passed; read offset 15 and exact caller-request-end reads/writes rejected without an access violation.
- Existing EXE control and 23-case Stage 7A suite remain green.

### Remaining system gates

The new span helpers are not an instruction decoder and the PAGE_NOACCESS tests are not DPRB-PROTOCOL-2 qualification against Decoder A/B. The exported symbols used by the tests are synthetic probes; no instruction semantics, vendor-derived vectors, or decoder implementation were added.

Intel public/commercial implementation and derived-corpus distribution use remain NOT_ADJUDICATED; Intel catalog/current revision/errata/processor applicability remain PARTIAL; AMD APM-derived RE remains EXCLUDED pending authoritative permission or changed controlling terms. Automatic source acquisition remains disabled. Corpus 0 / NOT_FROZEN; Decoder A/B NOT IMPLEMENTED; DPRB hardware-watchpoint proof against real decoder exports NOT RUN; final differential and PE-analysis integration NOT COMPLETE.

**Overall Reverse Engineering remains INCOMPLETE.** Keep PR #128 open/draft/unmerged, and do not promote this bounded native ABI qualification into a decoder or system-completion claim.


## Current next action — E.3.6.5.1-B.1.P.2 (2026-12-03)

The next executable action is **Exact-head Windows Publisher-Metadata Capture Qualification**, not B.2 dataset acquisition. A hardened local package was generated (SHA-256 905c8e999c51a276156767b66417a028a271962c4969471a5f34999a723704a9) with 37/37 offline capture tests passing, strict URL/final-URL and closed-report validation, strict metadata UTF-8/JSON handling, and separate fail-closed HTTP/content gates. It is not yet committed or Windows-qualified. Apply it to audit/h4-e36-2-decoder-contract, preserve the 14-test source-eligibility gate and audit JSON, then qualify the integrated 51-test suite and all existing Windows regressions on one exact final head. Inspect publisher metadata artifact hashes before updating the audit record. Do not fetch any candidate dataset payload. B.1 rights/provenance stays OPEN; B.2 BLOCKED; normative corpus 0 / NOT_FROZEN.


## 14. E.3.6.5–E.3.6.11 AMD64 reverse-engineering implementation sequence — 2026-12-04

The detailed implementation contract is [H4.0-E.3.6.5-to-E.3.6.11-Implementation-Blueprint.md](H4.0-E.3.6.5-to-E.3.6.11-Implementation-Blueprint.md).

| Milestone | Tracking | Dependency / status |
|---|---|---|
| E.3.6.5 Intel/AMD source eligibility and rights | #133, #134–#140 | PARTIAL/BLOCKED; authority re-entry audit complete, but no source admitted; exact written activity-specific authority and independent qualified review remain missing. See [authority re-entry audit](H4.0-E.3.6.5-Authority-Reentry-Evidence-Audit.md) |
| E.3.6.6 AMD64 catalog and processor applicability | #141 | PARTIAL_BLOCKED: 25 source-neutral coverage cells (24 UNKNOWN_SOURCE / 1 OUT_OF_SCOPE), zero instruction forms and zero processor applicability records; full declared-profile closure BLOCKED_NO_NORMATIVE_AUTHORITY |
| E.3.6.7 independently derived corpus and freeze | #142 | BLOCKED_NO_NORMATIVE_AUTHORITY: blocked-release enforcement gate WINDOWS CI PASS (192/192 combined tests); normative corpus remains 0 / NOT_FROZEN; no expected vectors are created |
| E.3.6.8 Decoder A | #143 | Not authorized until .7 is frozen |
| E.3.6.9 Decoder B | #144 | Independent implementation after .7; no shared decode logic with A |
| E.3.6.10 DPRB physical-read qualification | #145 | Requires both actual native exports and production adapter |
| E.3.6.11 differential, fuzzing and PE integration | #146 | Requires .5–.10 accepted |

Current release-source policy keeps Intel SDM-derived automated processing/corpus use and AMD APM/PPR-derived reverse engineering excluded unless exact activity-specific permission is independently established. Alternative candidate data remains reference/observation-only until file identity, provenance, rights and semantic quality are admitted. A narrower, source-backed decoder profile is preferred over an unsupported completeness claim.

The DevAgent self-hosted GitHub authorization milestone remains deferred until the reverse-engineering completion sequence is actually closed; this planning update does not start it.


## 15. E.3.6.5 current-release source boundary — 2026-12-04

E.3.6.5 current-release engineering admission is **CLOSED BY EXCLUSION**, not by legal clearance. The decision and validator are:
- `Docs/H4.0-E.3.6.5-Current-Release-Source-Boundary.md`
- `Docs/H4.0-E.3.6.5-Current-Release-Source-Boundary.json`
- `Tools/E3_6_5_1/source_boundary.py`
- `Tests/E3_6_5_1/test_source_boundary.py`

The current release admits zero normative sources, zero normative instruction forms and zero normative vectors. Intel SDM and AMD APM/PPR-derived inputs are excluded from this release's normative/automated corpus activities absent exact activity-specific authority and independent review. ISA Database, x86-64.net and BinPrey remain non-normative candidates; x86lean, sail-x86, K and ACL2 are secondary reference models, not official normative authorities. No candidate payload was acquired.

Windows exact code/test/workflow head `9df588f4a43d478e683afac9fdb995cf4be98b95`:
- E.3.6.5 gate [47309662054](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47309662054): SUCCESS, 88/88 tests; source-boundary, prior audit and activity matrix checks PASS; allowlist 0; corpus 0/NOT_FROZEN.
- Metadata-only capture [47309661987](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47309661987): SUCCESS, 11 metadata records / 105,260 bytes; no payload retrieval or parsing; BinPrey LICENSE/NOTICE HTTP 404.
- Compiler cross-artifact [47309661959](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47309661959): SUCCESS, R2.6 170, R2.7.1–R2.7.10 158, Stage 7A 23/23 and 124 evidence inputs.

Issue #133 and #134 remain open for any future positive source admission because no independent substantive rights review or authority-issued permission has been recorded. Issue #141 may now implement source-neutral catalog schemas/taxonomy and UNKNOWN_SOURCE / OUT_OF_SCOPE accounting only. Issue #142 remains BLOCKED_NO_NORMATIVE_AUTHORITY; Decoder A/B, DPRB and integration remain gated.


## 16. E.3.6.6 source-neutral catalog and processor applicability scaffold — 2026-12-04

Tracking: issue #141. Implementation paths:
- `Schemas/E3.6.6/amd64-instruction-form.schema.json`
- `Schemas/E3.6.6/amd64-processor-profile.schema.json`
- `Docs/H4.0-E.3.6.6-Coverage-Taxonomy.json`
- `Docs/H4.0-E.3.6.6-AMD64-Coverage-Catalog.json`
- `Docs/H4.0-E.3.6.6-Processor-Applicability.json`
- `Docs/H4.0-E.3.6.6-Excluded-and-Unknown-Coverage.csv`
- `Tools/E3_6_6/catalog_contract.py`, `Tests/E3_6_6/`, and `.github/workflows/e3-6-6-catalog-contract.yml`

The source-neutral inventory is 25 cells: 24 `UNKNOWN_SOURCE`, one `OUT_OF_SCOPE` for AMD PPR-derived third-party processor/feature fields. Instruction forms, supported forms, processor profiles, feature interpretations, OS-state observations and errata applicability records are all zero. The candidate AMD64 long-mode profile remains UNSELECTED. CPUID/OS-state observations are not architectural meaning; no feature or applicability is inferred.

**Acceptance status:** PARTIAL_BLOCKED / BLOCKED_NO_NORMATIVE_AUTHORITY for full profile/catalog closure. Source-neutral scaffolding alone passed exact-head Windows qualification: [run 47314856506](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47314856506), job 144979168110, code/test/workflow HEAD `3e05506d2029a68d638180d3cc6d96602d187833`, Windows Server 2025, Python 3.12.10, 117/117 combined E.3.6.5/E.3.6.6 tests, 0 failures, 0 errors, 0 skips; validator errors 0. Evidence artifact 15829972566, 1,832 bytes, ZIP SHA-256 `4aea93c2f02384683709bed6ea31148f5a6bdc42b6ba234fcc53c94e090a78d6`. The same final code HEAD passed [compiler cross-artifact / Stage 7A run 47314856493](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47314856493): R2.6 170/170, R2.7.1–R2.7.10 158/158, Stage 7A 23/23, source-encoding validation 166/166 files, exact evidence binding 124 inputs. E.3.6.7 stays 0 / NOT_FROZEN; Decoder A/B are not authorized. This scaffold does not claim complete AMD64 coverage.


## 17. E.3.6.7 normative corpus release dependency gate — 2026-12-04

The E.3.6.7 implementation is deliberately a **blocked-state release gate**, not a corpus generator. It reuses the qualified E.3.6.3-B vector contract and E.3.6.3-C derivation/freeze verifier. It cross-checks the currently admitted E.3.6.5 source decision, the E.3.6.6 empty/unselected catalog, and the canonical E.3.6.3 corpus manifest.

Generated artifacts:
- `Schemas/E3.6.7/amd64-corpus-release-gate.schema.json`
- `Docs/H4.0-E.3.6.7-Corpus-Readiness.json`
- `Docs/H4.0-E.3.6.7-Catalog-to-Corpus-Coverage.csv`
- `Docs/H4.0-E.3.6.7-Discrepancy-Ledger.json`
- `Docs/H4.0-E.3.6.7-Corpus-Release-Gate.md`
- `Tools/E3_6_7/corpus_gate.py`, `Tests/E3_6_7/`, and `.github/workflows/e3-6-7-corpus-gate.yml`

The readiness gate expects zero current-release normative sources, zero instruction forms, 25 catalog accounting cells (24 UNKNOWN_SOURCE / 1 OUT_OF_SCOPE), zero normative vectors, zero derivations and zero reviewer records. The coverage map gives every cell zero normative vectors. The canonical corpus manifest remains byte-identical at 0 / NOT_FROZEN. The existing E.3.6.3-C final release function is exercised with an empty package set and must reject release.

No vector, source payload, expected decode record, derivation, reviewer acceptance, corpus digest, or freeze record is created. Synthetic fixtures remain verifier-test-only. The discrepancy ledger says NO_NORMATIVE_DERIVATIONS_PERFORMED; unresolved discrepancy count is unassessed/null, not asserted to be zero.

**Milestone status:** BLOCKED_NO_NORMATIVE_AUTHORITY. The blocked-release enforcement gate passed exact-head Windows CI on code/test/workflow HEAD `c712119d6f899493947fcb21bc3cf995ac6000fc`: [run 47317104655](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47317104655), job `144986833035`, Windows Server 2025 / Python 3.12.10, **192/192 combined tests**, 0 failures, 0 errors, 0 skips; E.3.6.5 source and E.3.6.6 catalog dependency gates passed. Evidence artifact [15830009570](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47317104655/artifacts/15830009570), 2,053 bytes, ZIP SHA-256 `6b4288b9c412c4362fae36a7a56a311cb7452ecc3d1b542c9370dd4577d6adbe`.

The same exact code/test/workflow HEAD passed [cross-artifact and Stage 7A run 47317104627](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47317104627): R2.6 170/170; R2.7.1–R2.7.10 158/158; Stage 7A 23/23; UTF-8/no-BOM 171 files; R2.7.10 evidence binding 124 inputs. Artifact [15830478300](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47317104627/artifacts/15830478300), 12,200 bytes, ZIP SHA-256 `de5d37f27fb1f51c00581723d9840bcbf4f9977b40c46639c3cb3cdab0231bed`.

An earlier first E.3.6.7 attempt [47316919940](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47316919940) ran 190 tests and failed four E.3.6.7 assertions because the canonical corpus manifest contains an exact human-readable `note` field that the older C release predicate does not consume. The repair validates that exact note and removes only it from an in-memory projection passed to E.3.6.3-C; the canonical manifest and verifier remain unchanged. The later exact-head run passed 192/192.

This qualifies only the blocked-release enforcement and regression suite. It does not accept/freeze the corpus or authorize Decoder A/B. E.3.6.8–E.3.6.11 remain gated.


## 18. NC.1-A user-linked payload/compiler source screening — 2026-12-04

The user's requested GitHub sources have been screened and pinned in `Docs/H4.0-E.3.6.5.6.1-Linked-Payload-Repository-Audit.json` with a human-readable report. The screen confirms that the OpenCL reproducer is methodology-only, driver/Hyper-V workarounds are not compiler input, AMD-SP exploit research is excluded, OPTIMA is an unrelated enterprise data platform, IRON is an NPU API, and AMDGPU/GFX950 ISA is a separate GPU namespace. AOCL-Utils remains the CPU-side CPUID/profile candidate, subject to NC.2 per-file license and dependency review. Its SimNow mock profiles remain quarantined.

The bounded screen adds an offline fail-closed validator, adversarial tests, isolated runner and Windows exact-head workflow. Local preflight passed 15/15 tests on Python 3.13.5; Windows exact-head CI is pending. NC.1 overall remains PARTIAL_OPEN because this is limited to the user's links, not a complete repository/file-license census. E.3.6.5 normative allowlist remains 0; E.3.6.6 forms 0; E.3.6.7 remains 0 / NOT_FROZEN. Decoder A/B remain unauthorized; DPRB remains not run.

## 19. NC.1-A exact-head Windows qualification — 2026-12-04

The NC.1 user-linked repository audit implementation passed exact-head Windows CI on `d874e7c74ef9c0568b8acda7ead48eb1fc520bbf`: [run 47334417578](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47334417578), **13/13** tests, 0 failures/errors/skips. The same commit passed the existing Stage 7A [run 47334417408](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47334417408) and PE32+ DLL Export Profile [run 47334417438](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47334417438). This closes only the new NC.1 linked-source audit test gate. The full source/license ledger remains PARTIAL_OPEN; NC.2 AOCL-Utils CPUID file-level license/dependency review is next. The normative allowlist remains 0 and E.3.6.7 remains 0 / NOT_FROZEN.

## 20. NC.2 — AOCL-Utils CPUID file-level license and dependency boundary — 2026-12-04

Tracking: [Issue #147](https://github.com/Sharnou/Sharnou-Compiler/issues/147). Canonical report and ledger:
- `Docs/H4.0-E.3.6.5.6.2-AOCL-Utils-CPUID-File-License-and-Dependency-Audit.md`
- `Docs/H4.0-E.3.6.5.6.2-AOCL-Utils-CPUID-Source-Boundary.json`
- Offline validator/tests: `Tools/NC_2/`, `Tests/NC_2/`
- Windows exact-head gate: `.github/workflows/nc2-aocl-cpuid-boundary.yml`

The source pin is AOCL-Utils 6.0.0 commit `059f9a41719c6586507ad6f0bd9095565a1bbbf1`, tree `cf53c91406151ad2be61a92738980430a85d9f4b`. The root license states file-by-file BSD-3-Clause/MIT/NCSA licensing. The three-file minimal C core candidate (`cpuid_core.h`, `cpuid_flags.h`, `au_platform.h`) has individually inspected BSD-3-Clause headers. No code was copied or built.

C++ wrappers/CMake/generated header/test support are excluded from the minimal Sharnou runtime candidate. The header generator has no file-level license header in the inspected content and is excluded. Static review records Windows nonzero-subleaf loss, `usable == avail` without XGETBV/XCR0 gating, Zen mapping reliance on MockTest.hh and lack of normative per-row feature provenance. SimNow remains unread/quarantined (255 blobs / 85 directories).

**NC.2 status:** COMPLETE_STATIC_AUDIT_PENDING_WINDOWS_LEDGER_CI. This qualifies only the source/license/dependency boundary; a Sharnou-native adapter is a later, separately scoped implementation. NC.1 whole-repository-wide license census remains PARTIAL_OPEN. E.3.6.5 allowlist 0, E.3.6.6 forms 0, E.3.6.7 corpus 0 / NOT_FROZEN; Decoder A/B unauthorized; DPRB not run.

## 21. NC.2 — exact-head Windows qualification and next dependency — 2026-12-04

The AOCL-Utils CPUID source/dependency audit is **WINDOWS_CI_PASS_19_OF_19** on exact head `15b2be2f1474b064ef2ad031188e2a6164e6b7a8`: [run 47338229086](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47338229086), job `145059002105`. The 48 ledger file records were rechecked against the pinned upstream tree; blob IDs and tree sizes had zero mismatches. An earlier test run failed two string-expectation assertions; this was corrected and the first repaired run passed 19/19 before the final exact-head run also passed 19/19.

The three-file BSD-3-Clause pure-C CPUID core remains a source-reuse candidate only; no source was imported, built, or run. SimNow remains quarantined. The entire AOCL repository license census remains PARTIAL_OPEN.

**Next proposed action: NC.3 design-only Sharnou-native CPUID observation contract.** Define leaf/subleaf preservation, four-register result structure, per-core selection/affinity semantics, raw CPUID feature presence versus OS-enabled usability, and explicit unsupported/error states. This is a design/test-contract task first; no source implementation or external-toolchain dependency is implied.


## NC.3 — Sharnou-native AMD64 processor observation / NC.3A status

The no-contact processor-observation path is tracked by [issue #149](https://github.com/Sharnou/Sharnou-Compiler/issues/149). NC.3 design artifacts define exact CPUID leaf/subleaf inputs, EAX/EBX/ECX/EDX atomic outputs, separate CPUID-reported and OS-usable feature states, gated XGETBV/XCR0 checks, Windows processor-group/per-logical-processor snapshots and explicit outcomes. REA remains mandatory before any external source or dataset is copied, adapted or redistributed; AOCL SimNow mock data remains quarantined.

**NC.3A is WINDOWS_CI_PASS_62_OF_62** (static schema and adversarial validation only): run [47343719150](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47343719150), exact code/test/workflow head `54b1e164e3dbb7146a4ef41edd6e95c4ebf364a3`, Windows Server 2025, Python 3.12.10 pre-provisioned on runner; 62 passed, 0 failures, 0 errors, 0 skipped. Artifact [15847431149](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47343719150/artifacts/15847431149), 461 bytes; ZIP SHA-256 `8e12bafbcc8a4f72a0702bf0ebc06a77a684d6e3c1024322b84c357eeb4748ea`. The first run's uint64 schema-boundary defect was corrected and retained in the audit trail.

User-PC policy: **Sharnou Engine.exe is the only program allowed to be downloaded and installed on the user's PC.** No external application, utility, package, driver, compiler, assembler, linker, toolchain or test runtime may be installed there. CI uses only pre-provisioned runner software; no package/toolchain installation.

NC.3A does not execute CPUID/XGETBV, read XCR0, change affinity or qualify native behavior. NC.3B is the next scoped design/implementation gate and requires a separate Sharnou backend/import-table/ABI readiness review. E.3.6.5 source admission remains blocked; E.3.6.6 blocked; E.3.6.7 0 / NOT_FROZEN; Decoder A/B NOT AUTHORIZED; DPRB NOT RUN; E.3.6.11 NOT COMPLETE.


## NC.3B — Native CPUID readiness decision and NC.3B.1 repair (2026-12-04)

Tracking: [NC.3B issue #151](https://github.com/Sharnou/Sharnou-Compiler/issues/151). Full audit: Docs/NC.3B-Native-CPUID-Readiness-Audit.md. Machine decision: Docs/NC.3B-Readiness-Decision.json.

**Decision remains NO_GO_FOR_CPUID_EXECUTION.** The compiler has a literal AMD64 byte emitter and native Windows PE32+ build/run workflows, but it has no general instruction encoder, CPUID/XGETBV emitter, exact leaf/subleaf tests or atomic four-register output API. Three material readiness conditions remain: (1) RBX is a nonvolatile Windows x64 register and CPUID writes EBX; preservation is not yet implemented or tested, (2) the Windows x64 unwind policy and PE unwind metadata/OS tests are not qualified, and (3) the 8-byte request / 16-byte response buffer ABI, memory ownership, length guards and result status have not been frozen.

### NC.3B.1 — stack-probe root cause fixed

The previous generated prologue performed a single frame-size subtraction despite the compiler's minimum frame of 0x1110 bytes. A Sharnou-owned page-stepped stack probe was added; it touches each intermediate 4 KiB page and the exact target before changing RSP. It does not use __chkstk or any external CRT/compiler helper.

Windows evidence on exact code/test/workflow head 1d18c5110fa23061510c86f928b3da0a9d985256:
- [Run 47352333507](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47352333507): success; R2.6 170/170; R2.7.1–R2.7.10 158/158; frozen Stage 7A 23/23; NC.3B.1 stack-probe test succeeded; R2.7.10 evidence binding passed for 124 inputs.
- [Run 47352333682](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47352333682): success; DLL profile 26/26; DLL host invocation 33/33; String ABI 11/11; Stage 7A 23/23; stack-probe 4/4.
- [Isolated run 47352234261](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47352234261): success 4/4, 0x36A0-byte frame, executable output 300, SHA-256 903C45CDF3A0BFE11F09B9D9EB0C34684F01610CAB00FF293C1CA571211D743F.

The frozen Stage 7A file remains its original 23-case blob; stack-probe tests execute in a separate script/workflow step. No source pin used by the existing R2.7 evidence inventory was modified. The stack probe is now WINDOWS_CI_PASS within the tested 0x36A0-frame boundary. Exact 0x1000/0x1010 edge sizes and alternate page-size environments are useful follow-up tests; general unwind is a separate open issue.

### Dependency-ordered milestones after NC.3B.1

1. **NC.3B.2 — RBX nonvolatile preservation:** design and prove the leaf adapter/call-boundary register-save strategy, verify all argument/result values, and add a native caller-sentinel test before any CPUID execution.
2. **NC.3B.3 — Windows x64 unwind policy:** decide whether the primitive can be a bounded leaf and close the caller's unwind obligations, or implement .pdata/.xdata, Exception Directory validation and OS unwind tests.
3. **NC.3B.4 — Four-register wire ABI:** freeze the 8-byte leaf/subleaf request, 16-byte little-endian EAX/EBX/ECX/EDX response, status values, ownership/lifetime, non-null/range checks and exact buffer lengths.
4. **NC.3B.5 — CPUID emitter fixture:** validate encoding and output staging with execution still disabled; no public builtin or runtime execution yet.
5. **NC.3B.6 — CPUID GO/NO-GO checkpoint:** only after B.2–B.5 and exact-head Windows evidence; then authorize a single CPUID instruction path with nonzero-subleaf, atomic-four-register and RBX-preservation tests.
6. **NC.3C — Processor-group API/import boundary:** coordinated Sharnou import table, PE linker and verifier support; missing-API behavior and group affinity tests.
7. **NC.3D — XGETBV/XCR0:** require CPUID XSAVE and OSXSAVE, feature-specific state masks and additional OS permission checks.
8. **NC.3E/3F — Provenance-bound profiles and per-logical-processor snapshots:** REA-reviewed feature maps, group identity, affinity restoration and topology-drift semantics.
9. **NC.3G — Engine integration:** expose the capability only through Sharnou Engine.exe, with no separate user-PC program downloads or installs.

REA remains mandatory before copying/adapting/redistributing any external source or data. SimNow remains quarantined; no vendor contact; no C++, C++ wrappers, CMake or external toolchain. The normative E.3.6.5–E.3.6.11 gates remain unchanged and blocked.


### NC.3B exact candidate cross-gate rerun

Exact current candidate head 2e303b5f27ca2da9a527b2a68dd23fbf015bebc1 passed Windows run [47354563013](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47354563013): NC.3A contract 62/62; R2.6 170/170; R2.7.1–R2.7.10 158/158; frozen Stage 7A 23/23; NC.3B.1 stack probe 4/4; exact-head evidence binding 124/124. Artifact 15851541082 (12,205 bytes; SHA-256 08bca1aad403d38e7a4060ffb524642a85821ec512c2632ce5323966f26b9fd1). The branch's latest code/native readiness status is **NC.3B NO_GO_FOR_CPUID_EXECUTION**; the remaining blockers are RBX preservation, Windows x64 unwind policy and wire ABI. Stack probing is fixed for the tested 0x36A0 frame. NC.3B.2 RBX ABI proof is the next executable target.


## NC.3B.4 — Windows x64 SEH implementation and qualification (2026-12-05)

**Current implementation branch:** `nc/nc-3b-4c-1-native-seh-personality`, C1 exact head `3e7d0217ab40f48404d91a00fcd04c31c10c0e01`.  
**Next-milestone roadmap:** [NC.3B.4C.2–4G implementation roadmap](NC.3B.4C.2-to-4G-Windows-SEH-Implementation-Roadmap.md).

### Qualified and open predecessor chain

- 4A architecture/normative specification: PR #167, OPEN / DRAFT / UNMERGED; document present. This plan does not infer a separate 4A workflow result.
- 4B.1 encoder: PR #168, OPEN / DRAFT / UNMERGED; same-head rerun 46/46.
- 4B.2 handler-data serializer: PR #169, OPEN / DRAFT / UNMERGED; same-head rerun 74/74.
- 4B.3 independent raw-PE verifier: PR #170, OPEN / DRAFT / UNMERGED; same-head rerun 32/32 and 22 mutation rejections.
- 4B.4 Windows RtlVirtualUnwind: PR #171, OPEN / DRAFT / UNMERGED; same-head rerun 42/42.
- 4C.1 native personality ABI: PR #172, OPEN / DRAFT / UNMERGED; exact-head Windows run [47464161081](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47464161081) SUCCESS, 41/41, source/workflow head `3e7d0217ab40f48404d91a00fcd04c31c10c0e01`; artifact 15908777508, SHA-256 `fc67c60febbf3316a0de961e5e6992867e87043009e927e2a92dc3ff2ad26cd8`.

C1 proves direct callback ABI, register placement, stack alignment, 32-byte shadow-space coverage and PE export ownership. It explicitly does not invoke Windows exception dispatch, raise an exception, select a catch, transfer control or execute cleanup.

### Next milestones

| Milestone | Target | Status / tracking |
|---|---|---|
| 4C.2A | Manifest-bound C1 personality-leaf HandlerRVA admission, final PE check and independent B3 verification | WINDOWS CI PASS — push #47472800441 and PR #47472804870; 21/21 C2A + 57/57 B3 on both |
| 4C.2B | Same-frame generated RaiseException and raw KERNEL32.dll import/IAT proof | BLOCKED ON 4C.2A - [#182](https://github.com/Sharnou/Sharnou-Compiler/issues/182) |
| 4C.2C | Debugger-observed real Windows frame dispatch into the generated EHANDLER | BLOCKED ON 4C.2A AND 4C.2B - [#173](https://github.com/Sharnou/Sharnou-Compiler/issues/173) |
| 4C.2 complete | C2A, C2B and C2C independently Windows-qualified | BLOCKED UNTIL 4C.2C PASS |
| 4C.3 | Validated catch target and documented OS-mediated unwind transfer; inspect actual final PE imports | BLOCKED ON C2 — [#174](https://github.com/Sharnou/Sharnou-Compiler/issues/174) |
| 4C.4 | UHANDLER cleanup across exited frames, ordered exactly once | BLOCKED ON C3 — [#175](https://github.com/Sharnou/Sharnou-Compiler/issues/175) |
| 4D | Versioned exception envelope, reference ownership, catch lifetime, rethrow and terminal release | BLOCKED ON C4 — [#176](https://github.com/Sharnou/Sharnou-Compiler/issues/176) |
| 4E | Typed catch matching, nested lexical scopes and deterministic filters | BLOCKED ON 4D — [#177](https://github.com/Sharnou/Sharnou-Compiler/issues/177) |
| 4F | Same-process cross-module propagation under one exact runtime ABI, with module leases | BLOCKED ON 4E — [#178](https://github.com/Sharnou/Sharnou-Compiler/issues/178) |
| 4G | Security mutation, bounded stress/fuzz and full exact-head regression closure | BLOCKED ON 4F and frozen-baseline presence — [#179](https://github.com/Sharnou/Sharnou-Compiler/issues/179) |

Each milestone requires its own child branch from the exact qualified predecessor, PR and exact-head Windows x64 evidence. Keep PRs OPEN / DRAFT / UNMERGED until reviewed. No branch in this chain authorizes default-branch promotion, release, compiler-baseline replacement, CPUID or XGETBV.

### Critical engineering decisions and gates

- C2 uses an isolated child plus documented debugger events: the original application exception continues to Windows with DBG_EXCEPTION_NOT_HANDLED; only the exact test-only breakpoint at the generated personality RVA is consumed with DBG_CONTINUE. The event transcript must prove the OS entered the handler. A direct callback call, VEH or unhandled-filter substitute is not acceptable.
- C3 must select a catch target and transfer by a documented Windows unwind API. Microsoft Learn lists RtlUnwind and RtlUnwindEx with Kernel32.dll/Kernel32.lib requirements, but source declarations do not establish the final link. Inspect and hash the actual generated PE import directory; reject an undocumented/direct NTDLL import or any discrepancy.
- C4 separately proves EH/UH phase handling and the exactly-once cleanup order; ordinary return cleanup remains distinct.
- 4D defines object lifetime and rethrow. 4E defines type identity/search order. 4F adds module identity and unload leases. 4G alone integrates adversarial, stress and frozen regression closure.
- The M1-M6 83-case suite must be present and byte-verified before 4G can claim frozen-baseline parity. If it is absent, 4G remains blocked for that condition; do not synthesize or adapt it.
- Preserve the 4A v1 exclusions: no MSVC C++ EH interoperability, ARM64, kernel mode, VEH replacement, CHAININFO, dynamic function tables, hardware-fault translation, nested/collided Windows dispositions, cross-thread or cross-process exception transport.



### C2 feasibility audit and dependency correction (2026-12-05)

Static source review found that `Stage0/NC3B3BUnwindEncoder.ps1` and `Stage0/NC3B3CPeExceptionIntegrate.ps1` resolve HandlerRVA callback symbols only through ordinary `ledger.functions`. C1 deliberately emits `SharnouSehPersonality` as a native leaf in `ledger.leaf_ranges`. The existing encoder/integrator tests map ordinary functions as handlers, and the C1 41/41 suite directly calls the personality through a delegate without passing a handler map. The native leaf HandlerRVA path is therefore not qualified.

The original C2 has been split into three mandatory, independently qualified subgates:
- **C2A [#181]:** admit only the manifest-bound exact C1 personality leaf as a HandlerRVA target; synchronize the unwind encoder and final PE integrator; independently verify raw PE bytes; test an exact 32-byte zero-scope `SHAR_EH_DATA_V1` record and reject arbitrary leaves.
- **C2B [#182]:** generate a Sharnou function that calls imported `KERNEL32.dll!RaiseException` while its own EHANDLER frame is active; prove the raw final PE import directory, IAT and call site. Host-side P/Invoke is not a substitute.
- **C2C [#173]:** observe the Windows dispatcher entering the personality using the isolated debugger trace. Pass the original application exception to Windows with `DBG_EXCEPTION_NOT_HANDLED`; consume only the exact test INT3 at the personality entry with `DBG_CONTINUE`.

C3 is blocked until C2A, C2B and C2C all pass exact-head Windows qualification. The source-level issue is not a C1 test failure: C1 remains 41/41 on its recorded head, but does not test a handler map or actual RaiseException. This audit was static only; no compiler source was changed and no new Windows test was run.


### NC.3B.4C.2A exact-head acceptance (2026-12-05)

Implementation PR [#183](https://github.com/Sharnou/Sharnou-Compiler/pull/183) remains OPEN / DRAFT / UNMERGED. Exact C2A source/workflow head `3f3112b69435d232c84e55b25928dd5063d5de3b`, based on C1-qualified head `3e7d0217ab40f48404d91a00fcd04c31c10c0e01`.

Both full Windows x64 exact-head workflows passed:
- Push [47472800441](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47472800441): SUCCESS.
- Pull request [47472804870](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47472804870): SUCCESS.
- Each full 31-step workflow succeeded; no required skips or failures.
- C2A fixture: 21 PASS / 0 FAIL. Independent B3 verifier: 57 PASS / 0 FAIL; 22 C2A-specific adversarial leaf/manifest mutations rejected, in addition to the 22 inherited B3 mutation rejections.
- Inherited C1, B1/B2/B3/B4.4, NC.3B.3F, NC.3A, R2.6 and R2.7 gates passed on the same candidate.

Push evidence artifact 15911549372 SHA-256 `37a0353a35fcc9c7997b88f1ca5ccae996bb9cf9214bfc0dcdc1909173d4f2de`; PR evidence artifact 15912950734 SHA-256 `4d63ee42aac154387cef1db0e5cf916685c4777e11ade93b3c22b4eac9261b58`. Final PE SHA-256 `dac6ac3329bb9c79412bfc17b35750bfc8cdf389412393a9b5405ff4b2557f64`; HandlerRVA 0x111A; exact six-byte personality leaf; 32-byte zero-scope HandlerData SHA-256 `4983029d78c8253d877acebf443e498f4afb52d78e9fdeb224cb58f8e1328508`. The leaf remains outside .pdata; its .xdata is read-only/non-executable and dispatch remains disabled.

**Next target: C2B [issue #182]**, based on exact C2A head `3f3112b69435d232c84e55b25928dd5063d5de3b`. Prove the actual final PE import and same-frame call to `KERNEL32.dll!RaiseException`; no host-side P/Invoke. C2C [#173] remains blocked until C2B passes.

### NC.3B.4C.2B.1 — Windows x64 RaiseException emitter qualification PASS (2026-12-05)

Implementation PR [#187](https://github.com/Sharnou/Sharnou-Compiler/pull/187) is OPEN / DRAFT / UNMERGED. The exact source/workflow head is `4b9093dc5c9b6c096efc8e2faf7bc2d1b7b7151a`, based on the C2A-qualified head `3f3112b69435d232c84e55b25928dd5063d5de3b`.

Both full native Windows Server 2025 AMD64 workflows passed on the same candidate:
- Push [47479818851](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47479818851) — SUCCESS.
- Pull request [47479825887](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47479825887) — SUCCESS.
- All required workflow steps succeeded; no failures or skips.
- C2B.1 emitter/PE fixture: 23 PASS / 0 FAIL on both runs.
- Exact generated PE: 4,608-byte DynamicLibrary, SHA-256 `04b0b40b0c4512a7725a7498f8fbadfbd199dba4b994f26ecf46aaabd4cd8ab2`. Final raw import inventory contains exactly `KERNEL32.dll!RaiseException`; the default no-import DLL profile remains intact.
- Callsite: RVA `0x10D7`, bytes `FF 15 A3 1F 00 00`, target IAT RVA `0x3080`; owner EHANDLER HandlerRVA `0x1100`. Frame-local envelope/vector, 32-byte shadow space, stack alignment and zero-scope HandlerData were checked from final bytes.
- Push artifact [15915726370](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47479818851/artifacts/15915726370), SHA-256 `534638e4eb909da077736d369a4fee8cdaa28a1c7081412313cca0129007acd5`; PR artifact [15915249047](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47479825887/artifacts/15915249047), SHA-256 `d8caf7ff5e94460ee0f2082d4b741bdab9cddd0113e446f0718f274a15bd66e1`. Both artifact bundles were inspected; the PE and report agree byte-for-byte.

C2B.1 does not execute/load the DLL or call RaiseException. It does not observe first-chance exception delivery, OS dispatcher invocation, personality entry, catch transfer, cleanup or object lifetime. Those remain disabled. **Next executable milestone: C2B.2 issue #185**, starting from exact head `4b9093dc5c9b6c096efc8e2faf7bc2d1b7b7151a`. C2B.2 loads and executes in an isolated child, verifies the loader-resolved IAT and captures the original first-chance event while forwarding it with `DBG_EXCEPTION_NOT_HANDLED`; it must not claim HandlerRVA entry. C2C #173 then independently proves OS frame-based personality entry. C3-C4 and 4D-4G remain blocked until prior gates pass.


## NC.3B.4C.2B.2 — implementation candidate and exact-head qualification gate (2026-12-05)

**Qualified parent:** C2B.1 exact Windows-qualified head `4b9093dc5c9b6c096efc8e2faf7bc2d1b7b7151a`.  
**Implementation branch:** `nc/nc-3b-4c-2b2-windows-raiseexception-debug-r2`.  
**Tracking:** [#185](https://github.com/Sharnou/Sharnou-Compiler/issues/185), aggregate [#182](https://github.com/Sharnou/Sharnou-Compiler/issues/182).

The candidate adds a Windows PowerShell/.NET debug-event harness, isolated child processes, a loader-only control, exact C2B.1 DLL/hash admission, actual export invocation, loaded-image and IAT target verification, ReadProcessMemory validation of the child-local SENV envelope, and evidence that the original first- and last-chance events were forwarded with DBG_EXCEPTION_NOT_HANDLED. The evidence includes source/workflow SHA, child/parent process IDs, DLL base/SizeOfImage, owner export address, IAT RVA/slot/target, exception code/flags/parameters, envelope data, continuation decisions, child exit and disabled-boundary assertions.

This candidate is **NOT YET WINDOWS-QUALIFIED**. Do not assign a PASS based on generated source or workflow definition. The assistant did not execute native Windows tests. Required acceptance remains two independent Windows Server 2025 AMD64 runs (push and pull_request) on the same exact final candidate SHA, all predecessor suites passing with no skipped required gates, plus inspection and SHA-256 binding of both evidence artifacts.

The candidate leaves handler_entry_observed=false, dispatcher/native dispatch disabled, catch transfer disabled, cleanup disabled and CPUID/XGETBV unexecuted. It does not claim that the OS entered the Sharnou EHANDLER. Only after C2B.2 exact-head qualification may C2C #173 be implemented from that qualified head; C2C must independently prove the loaded-image-base + HandlerRVA test-only INT3 entry. C3 #174 remains blocked until C2C passes, followed by C4 #175, 4D #176, 4E #177, 4F #178 and 4G #179 in sequence. The frozen M1-M6 83-case regression archive remains mandatory for 4G acceptance.

No compiler backend, PE linker, runtime or Engine implementation source was changed in C2B.2 candidate generation. No predecessor PR was merged, no release/default-branch promotion occurred, and CPUID/XGETBV remains NO-GO.

## Current accepted position — C2C complete; C3.0 API/import admission active (2026-12-05)

C2C is no longer an implementation candidate. It is complete and exact-head Windows-qualified on `2035d416bc5997175ad9a6f126fd1832d0db5dd9`; push #47517434501 and pull_request #47517439013 each passed 36/36 steps, with no failures or skips. Its evidence proves real Windows entry at `LoadedImageBase + HandlerRVA`, the six-byte personality `MOV EAX,1; RET`, both single-step events, and the return to Windows dispatcher search. PR #189 remains open/draft/unmerged; no further C2C implementation is authorized.

The current executable gate is **NC.3B.4C.3.0 — Windows API and PE Import Admission (#190)**, implemented on `nc/nc-3b-4c-3-os-mediated-catch-unwind` directly from the qualified C2C head. Its purpose is to prove the real final PE imports `KERNEL32.dll!RtlUnwindEx`, that its compiler-owned indirect callsite targets the intended IAT slot, and that Windows' actual loader resolves this IAT slot to the Kernel32 export. The same test preserves the RaiseException import and verifies the default no-opt-in DLL remains import-free and deterministic.

The installed SDK header contains repeated RtlUnwindEx prototype occurrences. The corrected C3.0 parser now checks every declaration, admits only the typed `PUNWIND_HISTORY_TABLE HistoryTable` form and an ABI-equivalent `PVOID HistoryTable` spelling for the sixth pointer argument, requires at least one typed occurrence, pins the first five parameters to exact types/names/order, and records the variant counts and canonical signature hash. It compares `RtlUnwind` as an exact four-parameter fallback. The closed schema and Python validator independently verify occurrence counts, signature hashes, final PE imports, sidecars and callsite bytes.

C3.0 is not qualified until exact-head push and pull_request Windows Server 2025 AMD64 workflows succeed on the same final SHA with zero required skips/failures, and both evidence artifacts are inspected and SHA-256-bound. C3.1 #191 (deterministic current-frame catch selection without transfer) is blocked until C3.0 passes. C3.2 #192 (actual OS-mediated control transfer) is blocked until C3.0 and C3.1 separately pass. C3.3 #193 owns end-to-end Windows transfer qualification. No code that executes `RtlUnwindEx` or alters the production catch path is authorized in C3.0.

Hard controls: no catch transfer, UHANDLER cleanup, production exception-object lifecycle, CPUID/XGETBV, merge, default-branch promotion or release is authorized before its own downstream milestone. CPUID/XGETBV remains NO-GO / NOT EXECUTED.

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


## NC.3B.4C.3.2.2-B implementation sequence — 2026-12-05

Parent aggregate: [issue #202](https://github.com/Sharnou/Sharnou-Compiler/issues/202), [draft PR #203](https://github.com/Sharnou/Sharnou-Compiler/pull/203). B.1 workstream: [issue #204](https://github.com/Sharnou/Sharnou-Compiler/issues/204). Implementation branch: `nc/nc-3b-4c-3-2-2b-nonleaf-callback-helper-abi`.

### B.1 — distinct 64-bit pointer parameter ABI

Implement a true `Pointer` type independent of 32-bit Integer and the two-register String aggregate. Pointer occupies one GP argument slot, homes and reloads as qword, and is subject to strict no-implicit-conversion rules. B.1 includes a bounded opaque pointer producer/equality operation, an opt-in high-half assertion intrinsic for the test build, four positive runtime/codegen checks, nine negative compiler cases, and regression reruns for String ABI and Stage 7A. The current candidate implementation is in `Stage0/SharnouCompiler.ps1`; test/docs/workflow paths are tracked by #204.

B.1 is not aggregate B acceptance. A preliminary Windows Server 2025 push run passed at an earlier candidate SHA; the final branch head still requires same-SHA push and PR qualification plus artifact inspection. The full B implementation must then complete:

- **B.2 callback:** compiler-owned separate nonleaf PEXCEPTION_ROUTINE with exact four 64-bit callback arguments, without changing the frozen C1 personality leaf/default image.
- **B.3 callback/helper ABI:** preserve all four callback register values across a compiler-owned helper call.
- **B.4 staged call ABI:** construct the exact six RtlUnwindEx arguments in RCX/RDX/R8/R9 and [RSP+0x20]/[RSP+0x28], prove 48-byte caller area and alignment, and retain a final indirect IAT callsite that is unreachable and not executed.
- **B.5 unwind ownership:** exact ownership-ledger and .pdata/.xdata/UNWIND_INFO coverage for callback and helper.
- **B.6 independent verifier:** separately implemented raw-PE/instruction/unwind/call-target verifier with adversarial mutations; no shared emitter logic.
- **B.7 OS observation:** Windows Server 2025 AMD64 disposable child/observer proves actual dispatcher entry, callback-helper preservation, six staged values and untouched borrowed records.
- **B.8 final evidence:** same-final-SHA Windows push and PR qualification, all mandatory predecessor checks zero skipped/failed, both evidence archives downloaded, inspected and SHA-256 verified.

C3.2.2-C remains blocked until every B gate is accepted. `RtlUnwindEx` invocation stays DISABLED / NOT RUN; no CONTEXT modification, OS-mediated control transfer, catch landing execution, cleanup/UHANDLER, exception-object lifecycle, CPUID or XGETBV is authorized by B.1.
