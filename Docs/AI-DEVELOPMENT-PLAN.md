# Sharnou Compiler and Engine - Accepted Development Plan

**Last maintained:** 2026-11-30 Africa/Cairo
**Repository:** `Sharnou/Sharnou-Compiler`  
**Default branch observed:** `Sharnou-Compiler`  
**Current focus:** CA-2026-11-30 compiler integrity audit; CA-4.6 PageRVA, CA-4.8 ImageBase and CA-4.9 optional-header/data-directory audit have Windows evidence; CA-4.9.1 verifier repair next, followed by CA-4.10-CA-4.12 and CA-6  
**Status source:** `Docs/AI-SESSION-STATE.md`; mandatory process: `AI_START_HERE.md`.

This is the master roadmap/map for the accepted Sharnou direction. A status marked user-reported records the user's Windows validation report, not an independent test executed by the AI.

## Current qualification gate - 2026-11-30

PR #75/#76 preserve the E.3 forensic and isolated Fix1 work. The E.3.2 candidate remains the frozen 83-case reference. Its latest exact-head rerun in Windows workflow [46429244052](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46429244052) passed exactly 83 executed, 83 passed, 0 failed, 0 skipped (artifact [15382838709](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46429244052/artifacts/15382838709)). The unmodified historical original M1-M6 replay remains separately preserved at 79 executed, 36 passed, 43 failed, 0 skipped (artifact [15383013425](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46429244052/artifacts/15383013425)).

The broader compiler integrity campaign is tracked by draft PR #78 and issue #77. CA-1 reproduced five malformed IAT/import verifier gaps; CA-1.1 verifier hardening and CA-1.2 Stage0 FirstThunk layout repair passed 119 post-fix assertions in Windows runs [46387172493](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46387172493) / [46387209850](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46387209850), PRs #79/#80. CA-2.1 reproduced four PowerShell CallDepthOverflow families at depth 768; CA-2.2 bounded recursion passed 13/13 on run [46405082448](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46405082448), PR #89. CA-3.1 reproduced high-bit U64 immediate rejection; CA-3.2 unsigned-width-aware serialization passed the 81-case ABI planner matrix and high-bit boundary checks on runs #46397998771/#46398042379, PR #87. CA-5.2 atomic last-known-good output publication passed Windows run #46403116332, PR #88.

CA-4 has now progressed through four evidence-backed increments. CA-4.1 reproduced two invalid entrypoint/unwind mutations; CA-4.2 now binds Stage0 AddressOfEntryPoint to the first bounded RUNTIME_FUNCTION.BeginAddress and rejects both mutations (run #46426176499, PR #92). CA-4.3 reproduced three more verifier gaps: SizeOfHeaders under-reporting, executable .idata, and writable .reloc (run #46428342466, PR #93). CA-4.4 fixes those rules in the isolated verifier candidate and passed exact-head Windows run [46429244052](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46429244052) on code head `a669cfb823b96b5e85e1c13f4cdb98d1d5cc1151`, PR #94. The post-fix mutation artifact [15384751649](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46429244052/artifacts/15384751649) has a clean positive control and rejects all three pre-fix mutations with their specific diagnostics (3 rejected, 0 accepted, 7 assertions).

The same full CA-4.4 workflow passed the inherited CA-2.2, CA-4.2, H.4.0-B/C/D, E.1/E.2/E.3.1, original M1-M6 replay and frozen E.3.2 final evidence gate. This is an isolated candidate qualification; PR #94 and all other audit/repair PRs remain draft/open/unmerged.

**Current disposition:** CA-4.6 PageRVA, CA-4.8 ImageBase and CA-4.9 optional-header/data-directory audit have Windows evidence on isolated candidate branches. CA-4.9 confirmed accepted invalid or Stage0-profile-inconsistent directory candidates; findings are in issue #102 and PR #107. Next code-bearing work is CA-4.9.1 verifier-only repair in issue #108. It must preserve GlobalPointer Size=0 and Security file-offset semantics and distinguish normative PE requirements from the Stage0 support policy. Follow with CA-4.10 section-table/image/file bounds, CA-4.11 .pdata/.xdata/UNWIND_INFO, CA-4.12 integrated PE qualification, then CA-6 provenance. E.3.2 stays frozen at 83/83; original historical 79/36/43/0 remains preserved. Baseline promotion, default-branch change, merge and release are not authorized. E.4 NOT STARTED; H.4.0-F CLOSED.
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


## SharnouDevAgent automatic GFX campaign - 2026-11-28

The user has requested automatic generation, verification, repair and draft-PR submission for all eleven graphics milestones. The machine-readable campaign contract is Projects/DevAgent/GfxCampaign.v1.json, validated against Schemas/DevAgent/GfxCampaign.v1.schema.json; the operating contract is Docs/DEVAGENT-GFX-MILESTONE-AUTOMATION.md.

- Scope: GFX-0.1 through GFX-0.8 and GFX-A.1 through GFX-A.3.
- Existing drafts: GFX-0.1 PR #39; GFX-0.2 PR #41. They must be inspected/reconciled, not regenerated or assumed accepted.
- Campaign policy: isolated worktrees, bounded repairs, typed tools only, exact-head Windows evidence, physical-GPU captures where required, one draft PR per milestone, owner acceptance before downstream integration, no automatic merge/release.
- Current implementation: DGA-GFX-0.1 campaign contract only. The native DevAgent local inference runtime, typed patch/rollback engine, durable restart recovery, accepted process broker and native GitHub/Actions adapter are not implemented/qualified on default. The campaign activation state is therefore BLOCKED.
- Required DevAgent sequence: DGA-0.2 deterministic campaign/DAG/evidence validator; DGA-0.3 durable task journal; DGA-0.4 read-only repository/Actions adapter; DGA-0.5 genuine in-process local inference; DGA-0.6 typed patch transactions; DGA-0.7 qualified process broker and security gates; DGA-0.8 specialist orchestration/review/repair/evidence; DGA-0.9 campaign runner and draft-PR lifecycle.

This approval of the desired campaign outcome does not waive Phase 2B.8, enable model-facing process execution, authorize arbitrary commands, or authorize automatic merges/releases. No campaign milestone is marked complete by the manifest alone.


### DGA-GFX-0.1 campaign PR status - 2026-11-28

Draft PR #42 is open at exact head 3434994d90f603adf82d8460f0977af8b59eb15a, based on default HEAD 36b07383cb0ee1996298724202454eb8aec57d98. Static JSON and dependency-DAG reconciliation found 11 milestone IDs, no missing dependency references and no cycle. This remains a declarative campaign contract only; its executor is not implemented or activated. DGA-0.2 is next.


## DGA-GFX-0.2 - deterministic campaign validation and post-GFX-0.8 evolution

DGA-GFX-0.2 adds a deterministic Windows PowerShell 5.1 contract validator and planner for the GFX campaign. It validates the eleven milestone IDs and graph, strict object fields and policy invariants, PR branch topology (including stacked PR #41), exact-head Windows and physical-GPU evidence contracts, and explicit owner acceptance. The offline CLI produces readiness and blocker reasons but does not generate code or write to GitHub.

The campaign now explicitly continues after GFX-0.8 through primary-source research, provenance capture, reproducible measured baselines, versioned improvement proposals, independent review and human acceptance. It is a declared policy, not a claim that a research daemon is already running.


## DGA-GFX-0.3 - durable task journal and restart recovery

The next DevAgent persistence increment introduces immutable append-only event records, SHA-256 record chaining, deterministic task IDs, idempotent operations, a typed task-state machine, immutable hash-bound checkpoints, and crash/restart recovery. Windows PowerShell 5.1 tests exercise lifecycle replay, repeated recovery, checkpoint restore, idempotency conflicts and corruption detection.

This is a local data-persistence primitive only. It does not enable autonomous model execution, process launch, network research, GitHub writes or a background research service. Hash chaining detects tampering but is not an authentication boundary; service-owned ACLs and the separate Phase 2B.8/R5 controls remain required.


## DGA-GFX-0.3 - qualified durable DevAgent task memory

DGA-GFX-0.3 now has a Windows PowerShell 5.1-qualified append-only task journal, record hash chain, deterministic idempotency keys, immutable checkpoint chain and restart recovery. The final code/test head is 847e9e7c3c5b07d02ce2cb21aa56caac1293e4fa. Both push and PR Windows runs passed; 30 tests passed, 0 failed, with source encoding/BOM and CLI Initialize/Inspect checks passing.

Resume requires a committed durable checkpoint. Replay rejects record sequence gaps, altered event bodies and altered checkpoint bodies. Repeated recovery is idempotent. This layer provides bounded task progress state, not model-conversation storage, an authenticated trust store, or an active background worker. Its Local named mutex coordinates within one Windows logon session only. Service-owned ACLs and Phase 2B.8/R5 gates remain separate prerequisites.


## DGA-GFX-0.4 implementation candidate

A read-only GitHub REST adapter is being implemented on the isolated branch devagent-gfx-readonly-github-adapter-20261128, based on the exact DGA-GFX-0.3 PR #44 head dba4e402f49162c3bd4b71ad0f1b0e90cf144c0e. The adapter is scoped to Sharnou/Sharnou-Compiler and typed GET operations for repository, branch, commit, source file, pull request, Actions runs and artifact metadata. Source bytes are pinned to a resolved commit and verified against Git blob SHA-1 plus SHA-256. Actions runs are bound to the requested full commit SHA.

Credentials use an interactive SecureString prompt, current-user DPAPI encryption and an owner-only local ACL. The adapter exposes no arbitrary URL/method, shell, process or write operation. Artifact payloads and job logs are not downloaded in this increment; GitHub's artifact digest is retained as provenance metadata only. Exact-head Windows qualification and independent PR review are pending. Autonomous execution, inference and background research remain disabled.


## DGA-GFX-0.4 - Windows-qualified read-only GitHub adapter

The DGA-GFX-0.4 adapter implementation and journal integration pass Windows PowerShell 5.1 qualification on code/test head bacde01986c701ca8735e0e27591bdba3f3b2235. PR run #46164332876 and push run #46164326875 passed. The adapter suite passed 44/44; the inherited DGA-GFX-0.3 task-journal regression suite passed 30/30. The exact docs-sync PR head is requalified by the same workflow.

The milestone supplies read-only repository, branch, commit, file, pull-request, Actions-run and artifact-metadata reads; source reads are commit-pinned and Git-blob-hash verified. Bounded metadata-only snapshots persist as deterministic DGA-GFX-0.4 qualification tasks using the DGA-GFX-0.3 journal. Credential storage is interactive, current-user DPAPI and owner-ACL protected.

Artifact archive bytes are not retrieved or independently hashed; the GitHub API artifact digest is metadata only. Current-user DPAPI is not a service SID broker. The adapter cannot write GitHub data, launch processes or run a worker. Model inference and autonomous source generation remain disabled.


## DGA-GFX-0.4 final exact-head qualification - 2026-11-28

The read-only GitHub adapter and DGA journal evidence path are qualified on final source/test head 27257e828cee3cea5a7ae76414d02f9b9ce975a. Windows PowerShell 5.1 push run #46165497856 and pull-request run #46165500947 both passed. The adapter suite passed 49/49; the inherited DGA-GFX-0.3 journal suite passed 30/30. Strict evidence-schema parsing, ASCII/no-BOM enforcement and credential-status CLI checks passed.

The final qualification includes a regression fix for root JSON array preservation in PowerShell. Empty, singleton and multi-page pull-request collection cases are now covered. DGA-GFX-0.4 remains a read-only adapter, not an autonomous executor. Live GitHub credential/API acceptance, artifact archive download and independent digest verification, service-owned credential brokering and authenticated journal storage remain outstanding.

**Next implementation:** DGA-GFX-0.5 - genuine Sharnou-owned in-process local inference. It must load an explicitly versioned/licensed model as data, perform real inference inside the native DevAgent process, enforce bounded context/token/resource limits, expose no unrestricted tool authority, and fail closed without a process-launch fallback. This is not authorization to activate model-facing process execution; Phase 2B.8/R5 remains a separate security gate.


## DGA-GFX-0.5H.4 - manifest-backed native Win64 typed imports (design candidate)

Tracking issue: [#56](https://github.com/Sharnou/Sharnou-Compiler/issues/56). The H.4 design branch starts from H.3's exact Windows-qualified candidate head `34c710f6ae49dab1d6f9e665808c5d0d3f091dca` and proposes converting the H.1 53-type / 17-structure / 21-import ABI manifest into a compiler-enforced closed import system.

**Status: GENERATED / DESIGN CANDIDATE / IMPLEMENTATION NOT STARTED.** H.3 is Windows-qualified (266/266 on exact PR head), but its current Stage0 source does not contain the separate PR #16/#17 ABI candidate changes. H.4 must reconcile those exact candidate branches, preserve their stack-probe/unwind and runtime ABI work, and close the remaining Issue #1 gates before emitting native imports. PR #16 and PR #17 remain open/unmerged; their tests are evidence for their own heads only.

The planned H.4 work is sequenced: (0) reconcile stack-probe/unwind and runtime ABI foundations; (1) strict manifest consumer and fixed-width/opaque-handle/pointer/structure type model; (2) signature-driven lowering of all four positional registers and stack arguments; (3) manifest-backed PE32+ import-table emission; (4) independent final-PE import verification; (5) a no-network WSAStartup/WSACleanup native smoke probe; (6) exact Windows regression qualification including frozen M1-M6 83-case and inherited DGA-GFX 198-case baselines.

The H.4 import surface remains restricted to the exact H.1 v1 allow-list (Ws2_32.dll, Secur32.dll, Crypt32.dll). No arbitrary DLL, ordinal import, delay import, dynamic loader, callback, variadic call, general pointer arithmetic, network connection, TLS, public crawl or model activation is in scope. The final executable's actual PE import table is the authority for its import set.

Follow-ons H.5 (native Winsock resolver/socket lifecycle), H.6 (native Schannel/Crypt32 TLS), H.7 (native bounded HTTP/crawler integration) and H.8 (controlled interoperability qualification) are planning entries only. They remain blocked until H.4 is accepted. Model readiness and Phase 2B.8/R5 authority remain unchanged.


 
## 2026-11-29 - H.4.0 immediate dependency

The immediate H.4 action is [H.4.0 ABI foundation reconciliation and qualification](https://github.com/Sharnou/Sharnou-Compiler/issues/58), not native API implementation. The H.3 / PR #16 / PR #17 source graph has been statically reconciled. PR #17 is the preferred ABI candidate because its history contains PR #16's stack/unwind work; only a path-limited transplant is permitted. H.3's Stage0 and PE verifier blobs match the ABI branches' common base, so the core compiler delta can be reviewed surgically without merging the divergent branch history.

Before H.4.1 imports begin, H.4.0 must close: (1) signature-driven assignment of all four positional Win64 register arguments plus stack arguments; (2) Windows OS `RtlLookupFunctionEntry`/`RtlVirtualUnwind` qualification on a Sharnou-generated frame; (3) M1-M6 archive provenance and the separate M1-M6/R25-R4 comparison; and (4) same-head Windows ABI plus inherited DGA-GFX qualification. PR #18 is not an H.4 dependency because it bundles the process broker.

State: **H.4.0-A static audit complete; source integration and runtime qualification not started; issues #1 and #9 remain open.** No networking, TLS, crawler, inference, or model-controlled process execution is enabled.


## H.4.0 - Windows x64 ABI and OS-unwind qualification track

H.4.0 is a separately tracked compiler-foundation qualification sequence. It does not imply native self-hosting or autonomous DevAgent readiness.

| Milestone | Scope | Current evidence / disposition |
|---|---|---|
| H.4.0-A | Commit/source-graph and candidate ABI audit | Static audit recorded |
| H.4.0-B | Path-limited ABI transplant, stack probing and unwind metadata | Windows-qualified candidate; PR remains open/unmerged |
| H.4.0-C | Typed signature-driven Win64 register/stack call marshalling | Declared integer/pointer subset Windows-qualified; unsupported ABI classes remain rejected |
| H.4.0-D.1-D.5 | Real Windows OS lookup/virtual-unwind for one frame, nested frames, control-PC phases, leaf functions and large stack-probed frames | D.5 exact-head Windows CI passed 11/11 on `f830cbccb8ede41566bac9d4aa1ad582692819e9`; PR #66/#67 remain open/unmerged |
| H.4.0-E | Original M1-M6 archive/sidecar provenance and exact M1-M6 versus R25-R4 inventory/content comparison | Issue #68; design recorded, blocked pending owner-approved raw archive and sidecar bytes; comparison and 83-case replay not run |
| H.4.0-F | Final exact-head ABI/foundation reconciliation and acceptance | Not started; depends on B/C/D/E evidence |

The H.4.0-E gate must independently hash both historical ZIP byte streams, verify the M1-M6 original SHA256SUMS sidecar against raw extracted members, compare deterministic per-entry path/size/SHA-256 inventories, and classify the baselines as identical, equivalent-candidate (owner review required), different, or blocked. Matching 83-case totals are not proof of identical baselines. Preserve frozen source files byte-for-byte and isolate the Stage 7A compatibility adapter from the historical test artifacts.

No default-branch merge, release, or final ABI acceptance is implied by a passing candidate PR workflow. H.4.0-F remains blocked until the B/C/D/E exact-head evidence is reconciled.


### H.4.0-E evidence update - 2026-11-29

The original M1-M6 and R25-R4 ZIP archives have now been located in the user Library, materialized as raw bytes and independently hashed. M1-M6 ZIP: 95,939 bytes; SHA-256 0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164. Its embedded Sharnou-Compiler-Milestone6/SHA256SUMS.txt is 12,820 bytes; SHA-256 61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9; 125 entries, all 125 matches, zero malformed/duplicate/missing/unlisted/mismatched records. R25-R4 ZIP: 1,526,590 bytes; SHA-256 CA01AEACB2E35C6E8039E58F15202A01399DAEA3E0A24E7B4D357772C8EF1274; 611 entries, zero duplicate names, CRC PASS.

An independent raw-archive inventory comparison classifies the baselines as DIFFERENT: 126 M1-M6 files versus 611 R25-R4 files; 111 identical common files; 15 changed common files; zero M1-M6-only files; 485 R25-R4-only files. The changes include frozen test scripts, a test fixture and the PE verifier, not only documentation or packaging. Matching 83-case totals are not evidence of equivalence.

This Python byte-level review is supplementary. The Windows PowerShell 5.1 auditor still requires a green exact-head workflow against synthetic adversarial fixtures and real archive inputs. The original M1-M6 83-case source suite still requires a separately recorded exact-head Windows replay. Preserve the original historical M6 compiler failure and the separately reported corrected Fix1 replay; do not promote either artifact as an owner-approved compiler baseline without source-to-result provenance and authorization.


## H.4.0-E - Frozen baseline provenance and Windows attestation

H.4.0-E is subdivided into independently verifiable slices. The M1-M6 original archive and R25-R4 archive remain distinct; matching 83-case counts are not equivalence evidence.

| Slice | Scope | Current disposition |
|---|---|---|
| E.1 | Deterministic non-ZIP64 archive/sidecar parser, safe path validation, member CRC/SHA verification, inventory comparison, synthetic adversarial tests | Implementation present; first Windows run failed at a PowerShell scalar .Count assertion; fix committed at E head 949f224... and exact-head Windows push/PR qualification in progress |
| E.2 | Run the archive auditor on exact M1-M6 and R25-R4 byte inputs under Windows PowerShell 5.1; verify sidecar and reproduce all inventory/comparison paths | Design at issue #71; blocked on E.1 exact-head Windows pass and pinned evidence-package URL for the Windows runner |
| E.3 | Replay original frozen M1-M6 83 cases against current H.4 compiler with a separate, hash-bound compatibility adapter where necessary | NOT RUN; original source bytes must remain unchanged; require 83/83/0/0 |
| E.4 | Reconcile historical M6 import-table failure, separate Fix1 compatibility evidence, exact compiler/verifier/test runner identities and owner baseline decision | NOT STARTED |
| H.4.0-F | Final ABI/foundation acceptance using B/C/D/E evidence | NOT STARTED |

The prepared archive evidence package is pinned at SHA-256 `6e9e7e496e2ac718234c6688108a1534f8828098e6517d546817ad0d638f6be6` and contains the exact M1-M6 ZIP, its original embedded SHA256SUMS file, the R25-R4 ZIP and supplementary byte-level reports. A Windows Actions job cannot read the ChatGPT working directory; E.2 must use an owner-attached or owner-hosted HTTPS copy and verify the package digest before opening it. No archive member may be executed.


## H.4.0-E.2.1 - HTTP media-type neutralization and byte-identity intake

**Dependency:** E.1.2 exact-head Windows qualification (PASS).  
**Active E.2 candidate:** PR #72, draft branch `devagent-h4-e2-windows-real-archive-audit-20261129`.  
**Entry evidence:** candidate `4c64286a2d1ee0dcc55298ad6727ea2bcbc39f4d` reached the real-archive intake with the inherited Windows suites and E.2 preflight green, then failed before response-body consumption at a strict Content-Type allow-list.

E.2.1 removes media type from the package identity decision while preserving all byte-level trust gates. The HTTP status must be 200; TLS and explicit single-host redirect policy remain; the Content-Length must equal the pinned package length; the stream is bounded; and the exact SHA-256 must pass before the ZIP is opened. The normalized media type, final download host and redirect count are recorded as non-authoritative transport metadata. Failure-phase evidence must state whether body download, digest verification, outer ZIP open and archive audit actually occurred.

### E.2.1 pass criteria

1. Both exact-head Windows push and PR runs pass the entire inherited matrix.
2. E.2 preflight validates manifest, URL, hosts, redirect bounds and MIME-neutral policy.
3. Package byte count and SHA-256 equal the immutable pins.
4. No ZIP API is invoked before package SHA-256 verification.
5. Windows parser reproduces the M1-M6 sidecar/inventory, R25-R4 inventory and full DIFFERENT comparison.
6. Windows evidence report artifact is produced and downloadable.

### Downstream dependency order

- **E.2.2:** independently review the Windows real-archive run manifest, sidecar evidence, inventories, full comparison arrays, tool hashes and run artifact. Accept E.2 only after exact-head reproducibility and evidence review.
- **E.3:** replay the original frozen M1-M6 83-case suite with the archive members preserved and any compatibility adapter isolated, separately hashed and reported. Preserve the historical M6 import-table failure.
- **E.4:** adjudicate the original M6 failure, separate Fix1 compatibility evidence, compiler/verifier identity and owner baseline selection. No archive substitution.
- **H.4.0-F:** remains closed until E.1-E.4 are fully complete and reviewed.


## E.2.1.2 - Preflight state synchronization

The candidate `17fae47f4f363008f199ebd06fb06bc7f93ddbc1` passed the inherited suites and E.1 synthetic tests, then failed the final E.2 preflight state assertion. The E.2 state in the manifest had been set to `RETRY_PENDING_CONTENT_TYPE_NEUTRALIZATION`, while preflight required `READY_FOR_EXACT_HEAD_WINDOWS_EXECUTION`. Commit `f552208acfeb40383a07fa02984a6e73ee02ef76` corrected only this manifest state and retained the earlier failure in `last_attempt`. New exact-head Windows runs #46298594336 and #46298598806 are queued/in progress. Package hash verification and real archive audit remain pending.


## E.2.1.4 - Path-specific immutable package-member limits - 2026-11-29

Run [#46299152969](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46299152969) reached the real outer-package validation after the parser correction. It verified the pinned outer package byte length and SHA-256, then failed closed because the pinned R25-R4 ZIP member is 1,526,590 expanded bytes but the extraction path used a generic 600,000-byte member cap. No original archive audit began.

The remediation binds the three large immutable package members to their sizes in the versioned manifest: M1-M6 95,939 bytes, original sidecar 12,820 bytes and R25-R4 1,526,590 bytes. Each is checked for exact length before extraction and receives that exact per-member extraction bound. Supplementary report members retain the 600,000-byte default and the 3,000,000-byte aggregate expansion ceiling remains unchanged. The evidence package and historical archives are not modified.

Next: exact-head Windows qualification of this corrected member-bound logic; then complete Windows archive auditing and artifact review (E.2.2). E.3 and E.4 remain blocked until E.2 is independently accepted. H.4.0-F remains closed.



## H.4.0-E.2 acceptance and E.3 replay implementation - 2026-11-29

E.2 is accepted on exact candidate head `8f3c281eee24ccc9564216a31a70edb024020b99`. Windows push run [46304342502](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46304342502) and PR run [46304347716](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46304347716) both succeeded. The exact-head push artifact ID is `15327492786`, size 130,953 bytes, SHA-256 `2d8ac71e1b7403791aa3a2cc4253e284987b0009f1804d9c616906f382cdbe73`; independent review passed 40 evidence checks. E.2 confirmed M1-M6 126 files, original sidecar 125/125, R25-R4 611 files, and full DIFFERENT comparison (126 common, 111 identical, 15 changed, 0 M1-only, 485 R25-only).

E.3 is now the active engineering target. The Windows workflow binds E.3 to the same successful E.2 workflow run and verified archive path. It executes the original five M1-M6 test suites independently (25+20+4+25+9=83), with hash-bound original runner/compiler/verifier identities, a pristine extraction and byte-identical 126-file execution workspace, per-case results, process exit codes, complete stdout/stderr, and generated PE hashes. The exact archived compiler and PE verifier are executed from the verified workspace; all five original test drivers and the Stage 2 `if (1)` negative fixture remain unmodified. No current H.4 compiler/verifier, compatibility adapter, R25-R4 toolchain or Fix1 material is substituted. The archived one-shot wrappers are not executed.

E.3 awaits exact-head Windows qualification with the original archived compiler/verifier and all five original M1-M6 test drivers. Require 83/83, 0 failed, 0 skipped, matching summary/success markers and complete artifact inspection before acceptance. The historical M6 import-table gate remains FAILED; Fix1 evidence is not substituted. E.4 remains NOT STARTED and H.4.0-F CLOSED. Do not merge PR #72 or change the default branch.


### E.3.1 payload-integrity regression

Run #46321679625 failed in preflight because the committed gzip forensic source payload failed CRC validation. The gate correctly stopped before touching the frozen archive. Reissue and hash-verify the payload before restarting E.3.1; no PE evidence or root-cause claim exists.


## H.4.0-E.3.1 / E.3.2 status update - 2026-11-30

E.3.1 has now retained the actual rejected Windows PE and completed an independent byte-level review. The defect is identified: the M1-M6 import builder allocates the IAT at offsets that overlap the IMAGE_IMPORT_DESCRIPTOR array. The third import-set IAT aliases the required all-zero descriptor at RVA `0x30A0`; the Import and IAT directories overlap by 68 bytes. See `Docs/H4-E3.1-INDEPENDENT-PE-REVIEW-2026-11-30.md`.

E.3.2 is an isolated compiler-candidate repair, not a historical-baseline rewrite. It computes descriptors plus the null terminator first, starts all IAT arrays at aligned .idata offset `0xB8`, derives the IAT directory range from one allocation map, and relocates all existing code-call IAT fixups through that map. The original archived PE verifier and five test drivers remain unchanged. Transformation tests and a same-run gate for the actual retained PE bytes/parser report are integrated in branch `devagent-h4-e3-2-import-layout-fix1-20261130`, draft PR #76.

Exact-head Windows workflow [46333190686](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46333190686) on `244b7ae83b059b5f40399989b965c69a68cb42af` completed SUCCESS. The isolated Fix1 replay passed 83 executed, 83 passed, 0 failed, 0 skipped; the generated Hello.exe SHA-256 is `8371aad207135aa2213e963b9223dec006ca2db8578bdb215e68bd59dbe4d23e`. Independent byte inspection confirmed eight descriptors, a full zero terminator, separate import/IAT directory ranges, eight terminated IAT and lookup arrays, and 25 imports. The original replay in that same workflow still reproduces 79/83 (36 pass, 43 fail, 0 skipped), preserving the historical result.

E.3.2 candidate qualification: PASS. Baseline promotion and release remain unauthorized; PR #75/#76 remain draft. E.4 remains NOT STARTED; H.4.0-F remains CLOSED.

## Latest engineering session - CA-2026-11-30 compiler integrity audit - 2026-11-30

CA-1 is qualified on the isolated PR #79/#80 stack. Pre-fix Windows mutation run [46385155224](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46385155224) proved five IAT/import-descriptor verifier gaps. Verifier hardening now rejects IAT directory under-reporting, directory overlap, FirstThunk/lookup mismatch, nonzero IAT terminators, and overlapping FirstThunk arrays.

The new verifier exposed a genuine Stage0 emitter overlap: USER32 IsWindow's IAT at `.idata+0x168` consumed its zero terminator at `0x170`; the process-query IAT began at `0x170`. CA-1.2 moved the whole process-query table to `0x178` and updated the native smoke-import map, typed import registry, generated import-set and standard-library offset table.

Combined source head `b1fb9a703e44a691d76726d5472444bd68dfcd2e` passed exact-head Windows push run [46387172493](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46387172493) and PR run [46387209850](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46387209850). CA-1 passed 119 assertions, with all five malformed PE mutations rejected for their intended diagnostics. The post-fix artifact [15361222219](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46387172493/artifacts/15361222219) was downloaded and independently parsed: baseline PE SHA-256 `c43ec6a671c47110114ea40e099c99e28ec3d7ab1dd02611a21e9a3fac470aff`; 11 disjoint section-backed IAT arrays, 33 imports, matching lookup values and zero terminators.

The combined run also passed H.4.0-B and the unchanged E.3.2 Fix1 reference at 83/83. The unmodified original M1-M6 replay still reports 79 executed, 36 passed, 43 failed, zero skipped. Historical evidence and frozen archives remain unchanged.

PR #78 is the audit evidence PR; PR #79 is the verifier fix; PR #80 is the Stage0 generator fix. All remain OPEN / DRAFT / UNMERGED. CA-1 is qualified, CA-2 through CA-6 remain PLANNED / NOT EXECUTED, and the broad compiler audit is not complete. No default-branch, baseline or release promotion is authorized.


## Latest compiler-audit progression - 2026-11-30

CA-2.2 bounded recursion repair is Windows-qualified on isolated PR #89: run [46405082448](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46405082448), head `db60699bceb25f1b2eeaaba77715177fbe95dd8f`, 13/13 adversarial cases/assertions passed. This tests unary 64/65, expression/call nesting 24/25, block nesting 64/65, semantic AST depth 64/65, the 768-module acyclic chain and a two-module cycle. Positive boundary cases pass the independent PE verifier; over-limit cases emit source-located errors and no executable.

The same full workflow reran the frozen E.3.2 Fix1 reference, exactly 83/83, artifact #15371399658. The original unmodified historical M1-M6 replay remains 79/83, 36 pass / 43 fail / 0 skipped. Frozen reference and historical failure are not changed.

CA-4.1 is the next audit-only workstream: independently test whether the PE verifier ties AddressOfEntryPoint to a valid RUNTIME_FUNCTION range/prologue in .pdata. Current static observation is a hypothesis only; a fresh compiler-generated PE mutation and Windows unchanged-verifier observation are required before any verifier patch. CA-6 cross-component provenance remains open. The broad audit is not complete.

## Latest engineering session - CA-4.3 / CA-4.4 PE section-header integrity - 2026-11-30

CA-4.3 Windows mutation audit run [46428342466](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46428342466) confirmed that the pre-fix verifier accepted three malformed PE variants: SizeOfHeaders below the complete header/section-table extent, executable .idata and writable .reloc. Artifact #15383715990 retains the clean baseline and the three one-DWORD mutants.

CA-4.4 verifier repair PR #94 requires the complete FileAlignment-rounded SizeOfHeaders extent, forbids execute on .idata, and requires .reloc to be read-only initialized discardable data. Full Windows workflow [46429244052](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46429244052) completed SUCCESS; the clean baseline passed and all three exact pre-fix mutants were rejected with intended diagnostics. Artifact #15384751649 records 3 rejected, 0 accepted, 7 assertions.

That same exact-head workflow reran frozen E.3.2 at 83/83 and preserved the original compiler replay at 79 executed / 36 passed / 43 failed / 0 skipped. CA-4.4 is qualified only on its isolated draft branch; no default branch or baseline promotion. CA-4.5 relocation-block audit is next; CA-6 remains open.

## Latest engineering sequence - CA-4.6, CA-4.8, remaining PE checks and CA-6 - 2026-11-30

CA-4.6 is Windows-qualified on the inherited CA-4.8 candidate stack. Run [46445275264](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46445275264) passed at exact tested head `a92516f52a6313be5405bf78fc41ceb323642de7`. Artifact [15391182336](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46445275264/artifacts/15391182336), 8,562 bytes, SHA-256 `3586f3e36b20469a7b3de1bc5a1730bc09d61306f168531661c913b86be328b3`, records the clean PE accepted and all four malformed relocation variants rejected: unaligned PageRVA while preserving the DIR64 target, SizeOfBlock 8, SizeOfBlock 11, and HIGHLOW instead of DIR64. Zero expectation and diagnostic mismatches. The repair closes only PageRVA alignment; PR #96 / issue #97 remain open/draft/unmerged.

CA-4.7 found that the unchanged verifier accepted an unaligned ImageBase when the .rdata relocation anchor was correspondingly adjusted. CA-4.8 now enforces 64-KiB ImageBase alignment. Exact-head PR run [46445287776](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46445287776) and push run [46445275264](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46445275264) both completed SUCCESS on `a92516f52a6313be5405bf78fc41ceb323642de7`. Artifact [15391880559](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46445275264/artifacts/15391880559), 6,971 bytes, SHA-256 `416090a3ddf68fffa0cd770585d763c52eff1ee811a73852c9933ebf69181f84`, records 25 assertions: clean PE accepted; aligned +64-KiB control accepted; unaligned +0x1000 ImageBase with updated anchor rejected by the new alignment diagnostic; aligned stale-anchor control rejected by the existing anchor diagnostic. The evidence-report code now counts and validates the JSON round-trip assertion, so report and console counts agree.

Inherited CA-4.2, CA-4.4, CA-4.6, H.4.0-B/C/D, E.1/E.2/E.3.1, original replay wrapper, E.3.2 candidate replay and final evidence gate all passed. The E.3.2 Fix1 artifact [15391936135](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46445275264/artifacts/15391936135), 120,753 bytes, SHA-256 `d70ac0825c78aa875284cb0ade9f6740200ef65d45c7a694b84f0a6c7d6422d3`, reports exactly 83/83/0/0, bound to the tested branch/commit/workflow run, with 44 generated-PE and 64 evidence-file inventory entries. The original historical replay artifact [15392535113](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46445275264/artifacts/15392535113), 59,240 bytes, SHA-256 `4962f73988f313fb1403e1b3cb79a0c6f14299630be1d28f726ed3e36a26fa47`, remains separately at 79 executed / 36 passed / 43 failed / 0 skipped.

### Remaining PE-verifier sequence

1. **CA-4.9 - issue #102:** optional-header length and all 16 data-directory entries; zero-pair semantics, declared count bounds, raw-backed ranges, overlap, unsupported nonzero directories, and Security directory file-offset rules.
2. **CA-4.10 - issue #103:** section-table ordering; raw-pointer/file and virtual RVA/image bounds; optional-header summary fields; COFF/subsystem/DLL flags; header slack, overlay and overflow cases.
3. **CA-4.11 - issue #104:** .pdata/.xdata DWORD alignment and topology; RUNTIME_FUNCTION/UNWIND_INFO bounds, aliases, overlap, ordering and orphaned records; unwind opcodes, slots and padding; actual Windows OS-unwind comparison.
4. **CA-4.12 - issue #105:** integrated exact-head differential run of prior clean and malformed cases, including cross-invariant combinations.

Every audit starts with fresh Stage0-generated PE fixtures and disposable mutations against the unchanged verifier. Record input/source/PE hashes, changed offsets, expected and observed acceptance, and exact diagnostic. Only demonstrated acceptance of an invalid Stage0-profile image justifies a repair; every repair remains isolated and requires Windows qualification.

### CA-6 - provenance consistency

After CA-4.12, execute issue #106. Map existing E.2/E.3 checks first. Then mutate cross-run/commit manifests, source/compiler/verifier/fixture hashes, PE producer identity, evidence inventories and cardinality, case totals/disposition, artifact ID/digest/bytes, and workflow attempt/retry boundaries. Recompute hashes/sizes from actual bytes at each boundary. This proves traceability within the GitHub Actions trust boundary; it is not independent cryptographic attestation.

### Promotion boundary

PR #96 and PR #101 remain OPEN / DRAFT / UNMERGED. CA-4.6 and CA-4.8 are candidate Windows qualifications, not CA-4 closure. No merge, default-branch update, baseline promotion or release is authorized.


## Latest engineering session - CA-4.9 PE32+ optional-header and data-directory audit - 2026-11-30

CA-4.9 is complete as an audit-only Windows-qualified milestone on branch `devagent-ca4-optional-header-audit-20261130`, exact tested code head `f46a5133e8da119aafb0b2476bc21b2b35c90d96`. Both full exact-head workflows passed: PR [46453628479](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46453628479) and push [46453612144](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46453612144). The unchanged PE verifier and Stage0 compiler were not modified.

The CA-4.9 artifact [15394504751](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46453612144/artifacts/15394504751) is 90,501 bytes, SHA-256 `0d09dc41b94cdeaf0f1fde5c1c7f768562a2472ce53997a259c9f1d1e3fe872e`. Its embedded report SHA-256 is `98da2a2ed7a79a0fd2aa8f1d4bea05182e32fb1ffd8670d3c56f889f9213aba7`. The audit recorded 57 mutations, 41 accepted invalid or Stage0-profile-inconsistent candidates, 8 rejected, 2 valid positive controls, 6 existing guard controls, zero mismatches and 26 assertions. Independent archive verification matched the clean PE and all 57 mutants (58/58 PE hashes).

Findings include a directory-count/physical-slot mismatch, nonzero reserved entries, invalid GlobalPointer Size, unsupported Stage0-profile directory entries, Export overlap and RVA extent defects, and Security file-offset out-of-file/overflow acceptance. Correct PE special semantics were retained: GlobalPointer may have a nonzero RVA with Size=0; Security uses a file offset, not an RVA. A bounded Security certificate-table positive control passed. Not every accepted optional extension-directory candidate is universally forbidden; the follow-on repair must distinguish normative PE rules from Stage0 directory policy.

The same full workflows passed CA-2.2, CA-4.2/4.4/4.6/4.8, H.4.0-B/C/D including real Windows OS-unwind checks, E.1/E.2/E.3.1 and E.3.2. E.3.2 artifact [15396490234](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46453612144/artifacts/15396490234) is 120,752 bytes, SHA-256 `2fa3760912b77c1a32660f4795cf25238464e774668818605bd058f230316c12`, exactly 83 executed / 83 passed / 0 failed / 0 skipped. Original replay artifact [15395271909](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46453612144/artifacts/15395271909) remains 79 executed / 36 passed / 43 failed / 0 skipped.

Next is CA-4.9.1 verifier-only repair [issue #108](https://github.com/Sharnou/Sharnou-Compiler/issues/108). It must validate physical directory slots, reserved entries, GlobalPointer, Security file-offset/certificate-table bounds, explicit Stage0 directory policy, and overflow-safe/raw-backed extents. After review and exact-head Windows qualification, proceed to CA-4.10 [#103], CA-4.11 [#104], CA-4.12 [#105], then CA-6 [#106]. PR #107 remains draft/open/unmerged; no default-branch update, merge, baseline promotion or release is authorized.
