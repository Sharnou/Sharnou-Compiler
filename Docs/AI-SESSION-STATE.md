# AI Session State - Sharnou Compiler

## 2026-12-22 — TRI-0.2C C4 CLOSE-02 verified and CLOSE-03 bounded qualification promotion

Audited CLOSE-02 commit `a7838a8c3f5852054f1d6ddab0bef69d786455e7` passed all 10 local gates, all 6 Windows Server 2022 runs (`51130502646`, `51130519613`, `51130502640`, `51130519545`, `51130502653`, `51130519558`), and all 12 raw artifacts (118 JSON files, 0 failures, audit SHA-256 `c89cfee9065211f7cd8b8d36bcefb61256d129cc66a9801b564e6569353a671d`). CLOSE-03 sets bounded C4 qualification `ACCEPTED` (`realDirect3DExecution=false`; standalone code-unit `DEFER_NOT_ACCEPTED`; frozen manifests unchanged).

## 2026-12-20 — TRI-0.2C C.4 evidence record and two-commit closure

### Technical candidate evidence (not the CLOSE-01 qualification gate)

The technical evidence base is commit `3a0239bd5063c09e391f2e75793806b4d2e9ae28` on `a4-d/c4-stage2-consumers-20261219`, PR #268. The three predecessor Windows Server 2022 workflows completed successfully on that exact candidate:

- Stage 2 consumers: run `50585517530`, artifacts `17349477685` and `17349880344`.
- Adapter recovery and dual independent PE verification: run `50585517534`, artifact `17349731704`.
- Native runtime qualification triad: run `50585517533`, artifacts `17349072592` and `17349138768`.

The downloaded raw artifacts were audited independently: 141/141 checks passed, 0 failed. Audit bundle SHA-256: `0c6515735ca02808fe9d45adb8b07be0cc11cf78d9789261b02394836e29cbf5`. This is an evidence-audit PASS, not an ACCEPTED qualification disposition. The audit itself left `qualificationDisposition=DEFER_NOT_ACCEPTED` and `qualificationPromotionAuthorized=false`.

The native runtime evidence binds final PE SHA-256 `34cb02c469dfb898b9bbad42764971f1c69588e430ce8f45b0504c5aca9e35ca` and canonical normalized trace SHA-256 `a3df4f0eb0c00b21becece184281fa7909ee01f3ba7e5366a30cead3268c9c31`. The executable has 29 imports: `KERNEL32.dll` (18), `USER32.dll` (9), `D3D11.dll` (1), and `DXGI.dll` (1). The legacy imports `D3D11CreateDeviceAndSwapChain` and `CreateDXGIFactory` remain in the import table and are loader-resolved. The disassembly audit found no direct indirect CALL/JMP targets to those legacy IAT slots; this is not a claim that the loader avoids loading the imported DLLs. The tested runtime boundary is a bounded compiler-owned simulated COM dispatcher and frame/trace path: `realDirect3DExecution=false`; no live D3D11 device creation or GPU rendering is claimed.

The frozen inputs remain byte-identical and are pinned by raw-file SHA-256:

- `Manifests/Tri02cComRuntimeProbeFrame.v4_1.json`: `7904c1ce512d3f1d9e26b85ba7e28d0eea4dab596018f030370ff4184ae57d8b`.
- `Manifests/Win64D3D11ComContracts.v1.json`: `c25b38b5933bb0597edee2b7a7743b6370ffef709c1dde762773be1a8b61ca92`.

### Closure sequence and disposition controls

`C4-CLOSE-01` records the predecessor evidence and makes stage-local producer/PE/runtime reports distinguish their own `stageDisposition` from the policy's overall `qualificationDisposition`. A producer-only report must never claim that its stage has independently qualified the final executable. The linked code-unit manifest therefore remains locally unqualified (`qualificationDisposition=DEFER_NOT_ACCEPTED`) while carrying a separate `overallQualificationDisposition` copied from the policy.

The policy remains `DEFER_NOT_ACCEPTED` in CLOSE-01. Promotion is not authorized by the predecessor runs or the 141/141 raw-artifact audit. CLOSE-01 must pass all three Windows Server 2022 workflows on the exact CLOSE-01 commit, and the generated JSON reports and artifacts must be downloaded and inspected. Only then may `C4-CLOSE-02` change the policy-level `qualificationDisposition` to `ACCEPTED`. The three workflows must then pass again on the exact CLOSE-02 head; the final reports must bind `qualificationDisposition=ACCEPTED`, and both frozen-manifest SHA-256 values above must still match before PR #268 can be considered for review or merge.

PR #268 remains OPEN / DRAFT / UNMERGED through the CLOSE-01 exact-head CI and raw-artifact review gate. After that gate passes, CLOSE-02 may promote the policy and mark the PR ready for review; the PR remains unmerged until the exact CLOSE-02 workflows and frozen-manifest hashes are reverified. No default-branch promotion, merge, release, or live Direct3D/GPU qualification is authorized by this evidence record.

## Current status supplement — TRI-0.2C C4 Stage 1/Stage 2 consumer verification (2026-12-19)

This supplement records the C4 Stage 2 implementation candidate and exact-head Windows evidence. It does not supersede any unrelated A4-C/A4-D or TRI-0.2C parent disposition.

- **Working branch:** `a4-d/c4-stage2-consumers-20261219`.
- **Implementation source commit:** `0f652a90f7f1b797e1c6216c22d937ef476f10d0`.
- **Draft implementation PR:** [#268](https://github.com/Sharnou/Sharnou-Compiler/pull/268), OPEN / DRAFT / UNMERGED; target branch `a4-d/c4-runtime-probe-v4-1-20261219`.
- **Target base head at PR creation:** `cdeb33ab58a6cc39f3c8d3bc605354ea9816a4da`.

### Phase 1 — Stage 1 producer and linked-manifest bridge

The Stage 1 producer files and `New-SharnouC4LinkedProbeManifest` bridge were already present on the target base and were not rewritten. The Windows exact-head workflow re-executed the producer and the intrinsic/manifest bridge tests:

- `Test-Tri02cComRuntimeProbeProducer.ps1`: PASS; 136-body linked code unit, 26 resolved external rel32 fixups, 26 method handlers, exact 128-byte dispatcher frame/UNWIND_INFO and trace publication contract.
- `Test-SharnouC4Intrinsics.ps1`: PASS; C4I001–C4I006 producer/lowering and linked-manifest bridge test completed.
- Code unit: 7,848 bytes; SHA-256 `b0200bc652d5a5dc41b40ebf1100b9dd361d36cbcce4f4fcd17d0af247042e3f`.
- Linked manifest: 136 bodies; manifest file SHA-256 `355d8922eb6a8c4f19819712be0cde7b8171d6176e11ed33d85f0a15a19a1799`; disposition `DEFER_NOT_ACCEPTED`.
- Fixture bundle: 48 bytes at `.rdata+16`, SHA-256 `9538022e7df7160e0b8a685237e944afa8ca0283ed32d04415e312b3024cc6bf`.
- Writable data image: 27,044 bytes. C4 `.xdata` contribution: 552 bytes.

### Phase 2 — Stage 2 consumers

The candidate adds C4-aware raw PE validation to `Tools/SharnouPEVerify.ps1` and the independent Python decoder `Tools/Verify-Tri02cComVtablePe.py`. The checks cover the pre-exception five-section layout and final seven-section layout, raw .text/body hashes and boundaries, 0–15-byte NOP alignment-gap exclusion from .pdata, the exact .data and .rdata contracts, dispatcher/frameless C4 UNWIND_INFO, all 136 C4 runtime-function mappings, C4 CALL/JMP rel32 ownership, dispatcher-owned labels, relocation exclusion and the preserved `31 C0 C3` worker tail. The ordinary `Encode-UnwindInfoRecord` function is compared byte-for-byte with the parent implementation.

### Exact-head Windows evidence

Workflow [50528293185](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/50528293185) completed SUCCESS on exact source head `0f652a90f7f1b797e1c6216c22d937ef476f10d0`, Windows Server 2022:

- Phase 1 producer/bridge job: SUCCESS.
- Phase 2 Stage 2 static consumer audit: SUCCESS; 87 checks PASS; PowerShell AST parsing passed for all 11 included PowerShell sources; Python `py_compile` passed.
- Independent clean-runner replay: SUCCESS; Stage 1 producer, intrinsic/manifest bridge and Stage 2 report were reproduced and compared against the uploaded exact-head artifacts.
- Stage 2 static report SHA-256: `a777935340f0a45c9227c3430df47aa567a776872f74a557253e34b4387609a9`.
- Exact-head Stage 1 artifact ZIP SHA-256: `fc99ccd66adf25dd49d6fd3757600660fe5785c2eec459f5d036f01edea80d72`.
- Clean-runner replay artifact ZIP SHA-256: `7cd57f3ba33c2a4f9f771d0aaec18b05049ff7fadb4f770799cea1fe6aa9231d`.
- Static artifact ZIP SHA-256: `2119e2738cb8bb99f0af5306f7e528f212e28048925224565c528c8fe3bc97ab`.

The static report explicitly records `PASS_STATIC_CONTRACT_AUDIT_ONLY`, `ordinaryUnwindEncoderUnchanged=true`, `windowsPeCompilationExecuted=false`, `nativeRuntimeTraceExecuted=false` and `qualificationDisposition=DEFER_NOT_ACCEPTED`.

### Qualification boundary and next gate

**C4 remains DEFER_NOT_ACCEPTED / NOT ACCEPTED.** This workflow did not compile the final Windows PE and did not execute native COM calls or verify native `SHC4REC1` trace records. No C4 runtime fixture or native trace verifier was generated in this phase. The next authorized phase, after the Stage 2 consumer CI is green on the final PR head, is to add `Tests/Fixtures/TRI-0.2C-C4-RuntimeProbe.sharnou`, `Tools/Verify-Tri02cComRuntimeProbe.py` and the Windows PE/native-runtime workflow. Acceptance still requires actual Windows PE compilation plus native runtime evidence for all 26 COM contracts and 176-byte `SHC4REC1` records. No merge, branch promotion or release is performed.

**Evidence category:** actual Windows Server 2022 CI for Stage 1 producer/bridge tests, Stage 2 static/PowerShell/Python checks and independent clean-runner replay; no PE compilation or native runtime evidence.

---

## Current status supplement — A4-C accepted; TRI-0.2A started (2026-12-17)

This supplement supersedes older status snapshots below where they conflict with the current A4-C and A4-D records.

- **A4-C.6 / #247: ACCEPTED / CLOSED.** Exact candidate: 60adc8002b1dc94c49a43cf8c1abe9ba9dd3626f; Windows Server 2022 workflow run 50138318573 passed both jobs. The closure evidence and artifact digests are in #247's final review comment.
- **A4-C parent / #224: ACCEPTED / CLOSED.** A separate parent-level evidence review was recorded after #247. It accepts only the bounded compiler-owned NativePointer/NativeBuffer construction, lexical lifetime, fixed-capacity local storage, synchronous registered borrowing and independently reproduced probe runtime.
- **A4-D / #225: OPEN / DEPENDENCY-ELIGIBLE / NOT QUALIFIED.** A4 (#222) and A4-B (#223) have their scoped ACCEPT dispositions, and A4-C is now accepted. This does not qualify COM dispatch, concrete D3D11 structure layouts or geometry rendering.
- **TRI-0.2A child / #265: OPEN / IMPLEMENTATION CANDIDATE / NOT QUALIFIED.** The fresh branch is a4-d/tri-0-2a-com-contract-20261217, created from exact base 60adc8002b1dc94c49a43cf8c1abe9ba9dd3626f. The current implementation scope is contract-only: a closed 16-interface / 26-method Win64 D3D11/DXGI manifest, strict schema, duplicate-key/IID/ABI/ownership validator, adversarial PowerShell tests and a two-job Windows Server 2022 workflow with a separate downloaded-evidence replay.
- **Source-audit corrections:** ID3D11DeviceContext::PSSetShader is included at slot 9; ID3D11RenderTargetView uses IID dfdba067-0b8d-4865-875b-d7b4516cc164. The supplied alternative IID is rejected. SDK metadata is pinned to microsoft/win32metadata commit 91b85c95305645db8495f88c016dde0a1f324aab, with exact d3d11.h and dxgi.h Git blob IDs in the contract manifest.
- **TRI-0.2A qualification state:** exact-head Windows execution and downloaded artifact inspection are PENDING until the workflow completes. No ACCEPT disposition is assigned, and no PR is opened before execution and artifact review.
- **Hard boundary:** no Stage0 compiler semantics/codegen changes, no COM/vtable instruction emission, no structure size/offset/padding qualification, no D3D11 device/runtime invocation, no GPU geometry draw and no final Engine dependency qualification. TRI-0.2B owns structure layouts; TRI-0.2C/0.2D own bounded dispatch/probe; TRI-0.2E owns actual indexed geometry and GPU output verification.
- **Next evidence gate:** execute the new workflow on the exact pushed candidate, inspect both Windows jobs, download and independently replay the TRI-0.2A archive and inherited A4-C6 aggregate, then record ACCEPT / REVISE / DEFER. Keep A4-D and TRI-0.2A unqualified until that review.


**Last updated:** 2026-12-17 Africa/Cairo
**Repository:** `Sharnou/Sharnou-Compiler`  
**Branch:** a4-d/tri-0-2a-com-contract-20261217  
**Purpose:** Latest durable status for every future AI-assisted compiler/Engine generation, debugging, testing, and repair session.

> This file is the live status snapshot, not a claim that the AI can monitor the repository in the background. Update it at the end of every completed AI work session.

## Current status supplement — 2026-12-16

This supplement supersedes stale milestone snapshots below where they conflict with the current A4-C workstream. Historical evidence entries remain preserved.

- **Active compiler branch:** `a4/a4-c4-r1-2-ast-scratch-planner-20261216`, initially based directly on the accepted R1.1 head `e0ac1253652349fbc8da47a36cb2ae1e29d50998`.
- **C4.4 / #252:** ACCEPTED for compiler-owned NativeBuffer initialization, bounded software-canary checks, lexical/call/fallback cleanup and test-only leading/trailing corruption detection. Exact source `59c2d654f81ce5ee3046bf5ae6e53ec622ac7781`; Windows run [49800376612](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/49800376612); artifact [17001032366](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/49800376612/artifacts/17001032366), ZIP SHA-256 `4e17fd3eec11ded2b2d11d1e79c9deca630d51556786a897dd2c14cb3022f896`.
- **R1.1 / #260:** ACCEPTED for the exact source-bound scratch inventory and contract. Candidate `e0ac1253652349fbc8da47a36cb2ae1e29d50998`; Windows run [49816104509](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/49816104509); primary artifact [17008387154](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/49816104509/artifacts/17008387154), SHA-256 `22140d8418874e3e76579bf320f497764a45e919419b548758a3a9135ec8f54f`; independent replay artifact [17009592436](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/49816104509/artifacts/17009592436), SHA-256 `0627806da79856bab76c3d9d35095dffb23737e0686e52e442e76cefe53b6773`. Verified high-water extent 4100 bytes (0x1004), aligned reservation 4112 bytes (0x1010), including WindowProbe's transitive 48-byte MSG use.
- **Duplicate cleanup:** earlier R1.1 inventory ticket #255 is CLOSED as duplicate of canonical #260. Parent issues #245 and #250 were updated to supersede stale child-status text.
- **Next eligible compiler implementation:** #261 R1.2 AST-derived per-function scratch planner is OPEN / IMPLEMENTATION-ELIGIBLE / NOT STARTED / NOT QUALIFIED. Its existing branch is `a4/a4-c4-r1-2-ast-scratch-planner-20261216`. #262 remains blocked until #261 ACCEPT.
- **Parallel independent verifier:** #263 R2.1 raw PE/.pdata/.xdata decoder is OPEN / NOT STARTED / NOT QUALIFIED. #264 remains blocked until #263 ACCEPT.
- **Parent dispositions:** #250 and #253 remain OPEN / DEFERRED / NOT QUALIFIED; cumulative NativeBuffer integration #254 remains blocked; C4 parent #245 remains OPEN / DEFERRED / NOT QUALIFIED; aggregate A4-C #224 remains DEFER / NOT ACCEPTED; A4-D #225 remains blocked.
- **Engine boundary:** #175 remains the outstanding wider exact-pin compiler subsystem audit under parent #88. #89 geometry renderer remains blocked; #76 product build/import closure remains blocked; #176 remains the final product acceptance gate. The existing solid-clear result is not geometry-renderer evidence.
- **Session activity:** repository issues #245, #250, #255 and #261 were reconciled; status was recorded in Compiler issue #8. No compiler implementation source was changed in this session. No PR, merge, default-branch promotion, product executable or renderer qualification was created.

## Current status at a glance

- **Accepted project direction:** self-contained Sharnou compiler, PE32+ linker, runtime/standard library, Engine, IDE, and Honour War for Windows x64.
- **User-reported completed history:** Milestones 1-6 passed on the user's Windows PC.
- **Current development focus:** NC.3B readiness audit remains `NO_GO_FOR_CPUID_EXECUTION`; actual CPUID/XGETBV emission and execution are unauthorized. NC.3B.1 fixed the page-probe prologue. Final NC.3B candidate head `2e303b5f27ca2da9a527b2a68dd23fbf015bebc1` passed Windows run [47354563013](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47354563013): NC.3A contract 62/62; R2.6 170/170; R2.7 158/158; frozen Stage 7A 23/23; separate stack-probe 4/4; 124-input exact-head evidence binding. Run [47352333682](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47352333682) on code/test head `1d18c5110fa23061510c86f928b3da0a9d985256` passed DLL profile 26/26, host 33/33, String ABI 11/11, Stage 7A 23/23 and stack-probe 4/4. Remaining gates: RBX nonvolatile preservation, Windows x64 unwind policy, and four-register request/result buffer ABI. The only program permitted to be downloaded and installed on the user's PC is **Sharnou Engine.exe**; no other standalone program/tool/package/driver/third-party executable is permitted. REA remains mandatory for any external source/data copyright, license, notice, attribution and provenance review. AOCL SimNow remains quarantined; no vendor contact. E.3.6.5 source admission remains BLOCKED; E.3.6.6 BLOCKED; E.3.6.7 0 / NOT_FROZEN; Decoder A/B NOT AUTHORIZED; DPRB NOT RUN; E.3.6.11 NOT COMPLETE.
- **Persistent AI status tracker:** [GitHub issue #8](https://github.com/Sharnou/Sharnou-Compiler/issues/8); update its body and this file after every completed AI generation/repair session.
- **Actionable blockers:** [Issue #1 - Windows x64 ABI and R25-R4 provenance](https://github.com/Sharnou/Sharnou-Compiler/issues/1); [Issue #9 - frozen 83-case baseline](https://github.com/Sharnou/Sharnou-Compiler/issues/9); [Issue #10 - user-local Milestone 7A acceptance](https://github.com/Sharnou/Sharnou-Compiler/issues/10); [Issue #14 - autonomous SharnouDevAgent](https://github.com/Sharnou/Sharnou-Compiler/issues/14); [Issue #133 - E.3.6.5 normative-source eligibility](https://github.com/Sharnou/Sharnou-Compiler/issues/133).
- **Milestone 7A repository implementation:** present on the `Sharnou-Compiler` branch; implementation commit `943d24d857b89b9b30a426c8fb4025c05413d6a8`.
- **Plan-map documentation commits:** `c403b4b725200000ba89944798a4bcca618c9885` (AI preflight), `5a5b2c89d0c0c0a4d85bb4111ecb145a83be7cb9` (master plan), `aeb086429bc98e5094bf4d881c02b9100e4cb893` (issue register), and `e47dd7d5634ed5ccc9302d2d59241790f6de3bdc` (README links). The current state file was subsequently updated to include GitHub issue numbers.
- **Milestone 7A Windows CI:** default run [46366900353](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46366900353) passed 23/23 on exact HEAD `66f44eaa354df93e373b02d81ccced002b3ec56a` (job `141674577333`); 8 positive runtime, 12 negative diagnostic, 3 instruction-presence checks. User-local acceptance remains NOT REPORTED.
- **Frozen 83-case repository baseline:** PR #6 head `9dfe1bc09685a6f7deb9d29b5192b1aae0686039` passes 83/83 in run [44700641397](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44700641397), and Stage 7A 23/23 in run [44700641419](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/44700641419) on the same head. PR #6 is OPEN / UNMERGED and 15 ahead / 73 behind at audit start; the baseline is absent from default. The manifest's original-manifest verification flag is unsupported until the original `SHA256SUMS.txt` is independently checked.
- **Next action:** execute NC.1–NC.2 from `Docs/H4.0-E.3.6.5.6-AMD-ROCm-GitHub-Only-Source-Pivot.md`: establish a pinned repository/file-level license and provenance ledger, then isolate the AOCL-Utils CPUID code files whose explicit headers authorize reuse. Keep its mock CPUID data quarantined until its independent provenance and licensing are verified. Do not contact Intel or AMD. Do not promote any implementation-derived records into E.3.6.7 normative corpus.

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


## H.4.0-E.3.6.2 architecture specification session — 2026-12-02

- **Repository:** `Sharnou/Sharnou-Compiler`; default branch `Sharnou-Compiler`.
- **Exact starting HEAD:** `0204cdb41d9b5c05e8cb413c9b36c843b21d9d24`.
- **Tracking issue:** [#127 — H.4.0-E.3.6.2 independent AMD64 decoder architecture](https://github.com/Sharnou/Sharnou-Compiler/issues/127).
- **Review branch:** `audit/h4-e36-2-decoder-contract`; changes are proposed only and must not be merged automatically.
- **Prior E.3.6.1 artifact:** package SHA-256 `893485e95088b83bbe7ffbf4836eedf9998c7263b3af3b6e8b8e1cadbd8608d6`; result remains SOURCE PROVENANCE PARTIAL PASS / BUILD AND DECODER QUALIFICATION BLOCKED. The artifact does not prove adapter builds or decoder execution.
- **Reference preservation:** iced-x86 v1.21.0, Zydis v4.1.1 and Zycore v1.5.2 remain pinned by exact commits and canonical tree-inventory digests in Issue #127 and the E.3.6.2 architecture document. They are not removed or silently upgraded. They remain source-level reverse-engineering and independent-reference material; no prohibited toolchain is used to build them.
- **Generated design artifacts:** architecture and normalized contract; A/B independence matrix; initial feature-scope matrix; machine-readable decision record. E.3.6.3 corpus is not frozen and neither decoder implementation has started.
- **Toolchain boundary preserved:** no MSVC, Clang, Visual Studio, MSBuild, CMake, downloaded toolchain, external compiler/assembler/linker, package installation or dependency resolution.
- **Work classification:** SPECIFICATION / STATIC REPOSITORY GOVERNANCE ONLY. No Windows build, decoder execution, PE verifier change, workflow dispatch, RE-5 run, baseline change, promotion or merge occurred.
- **Next gate:** E.3.6.3 — independently derive, review, hash and freeze the AMD64 golden corpus before either decoder implementation.


## SIES 1.0 central independence standard — 2026-12-02

- Added proposed central standard at `Docs/SHARNOU-INDEPENDENT-ENGINEERING-STANDARD.md` on review PR #128.
- Scope covers source ownership, declared/versioned dependencies, build/toolchain integrity, independent validation, data contracts, runtime/failure isolation, security governance and release manifests across Compiler, Engine, IDE, Graphics Compiler, DevAgent and Honour War.
- Standard explicitly preserves the prohibition on MSVC, Clang, Visual Studio, MSBuild, CMake, downloaded/hidden toolchains and external compiler/assembler/linker use. It allows already-present reverse-engineering tools only after exact environment/tool identity and evidence capture.
- This is a central proposed standard only. No other repository has yet been modified or certified as compliant.


## Windows CI source-encoding repair - H.4.0-E.3.6.2-R1 - 2026-12-02

- Repository: `Sharnou/Sharnou-Compiler`; working branch: `audit/h4-e36-2-decoder-contract`.
- Starting E.3.6.2 head before repair: `63b0964ba16e73a5066b47a079237b2b9e74477f`.
- Root cause confirmed from the Windows PowerShell 5.1 logs: the workflow treated every byte above 0x7F as an error while its documented policy permits valid UTF-8 without a BOM. Four failed runs on the E.3.6.2 branch (46847102399, 46847738980, 46848021154, 46848923781) all failed at the same encoding step on `Docs/AI-DEVELOPMENT-PLAN.md`; the Stage 7A test step was skipped in each run. These historical failures remain preserved.
- Repair commit `15b52e3e11799428def33fa80b7dfeadb96feee8` added `Tests/Test-SourceEncoding.ps1` with strict UTF-8 decoding, UTF-8 BOM rejection, NUL rejection, and four in-memory regression cases (ASCII accepted, valid non-ASCII UTF-8 accepted, malformed UTF-8 rejected, BOM rejected). The workflow was then corrected to use normal single-backslash PowerShell relative paths in commit `6f9a96d66b7c850ffc49eee26c74a35c93f1f75e`.
- Exact workflow blob SHA: `7ee7237803fdee449c0bef413966e3653627250e`. Exact encoding-test script blob SHA: `380a838a7e7d1c35cfc7184b352f4d7d16f0fe00`.
- Windows run [46856299966](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46856299966) completed SUCCESS on exact head `6f9a96d66b7c850ffc49eee26c74a35c93f1f75e`, Windows Server 2025 / PowerShell 5.1. Encoding regression cases passed 4/4; 30 repository files passed strict UTF-8/no-BOM validation; Stage 7A passed 23/23 (8 positive, 12 negative, 3 instruction checks); combined result PASS; zero failed or skipped required steps.
- The earlier corrected intermediate head `15b52e3e11799428def33fa80b7dfeadb96feee8` also passed run [46856225208](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46856225208), but the later run on `6f9a96d66b7c850ffc49eee26c74a35c93f1f75e` is the authoritative path-corrected result.
- Classification: WINDOWS CI PASS for the exact run/head above; the four prior failures are ROOT CAUSE IDENTIFIED / SUPERSEDED BY CORRECTED-HEAD PASS, not erased or rewritten. No compiler source, PE verifier, frozen baseline, RE-5 evidence, decoder implementation or corpus was changed. No PR was created, merged or promoted.
- Next gate: E.3.6.2-R2 contract/schema consistency audit. E.3.6.3 corpus freezing remains blocked until E.3.6.2 is reviewed and owner-accepted.


## R2.1/R2.2 session entry - 2026-12-02

- Starting branch head: `c8df3864053aa4d4e3386e052429120dbb5acf9e` on `audit/h4-e36-2-decoder-contract`.
- Began E.3.6.2-R2.1 and R2.2 as a specification-only contract correction. The prior flat status value conflated input completeness, architecture validity, and decoder implementation coverage; the generic consumed-length wording also lacked invalid/truncated/recovery semantics.
- Generated `Docs/H4.0-E.3.6.2-R2.1-R2.2-Status-and-Boundary-Semantics.md`. It defines four orthogonal dimensions (input completeness, architectural validity, decoder support, and CPU feature eligibility), cross-field invariants, legacy status migration, exact byte-window and examination semantics, the 15-byte cap, valid-only instruction length/address advancement, and stop/need-more-input recovery behavior.
- Updated the architecture document to mark its old single-status proposal as legacy/superseded by the R2.1/R2.2 addendum, and updated the machine-readable decision record to record the draft and defer schema generation.
- Static cross-check only: AMD APM Volume 3, publication 24594, Revision 3.37 (July 2025), sections 1.1.1 and 1.1.2, states the instruction encoding length is 1..15 bytes and exceeding the maximum results in #GP. This is preliminary reference context only; final official-document byte/revision/errata pinning remains E.3.6.3-A.
- No JSON Schema, compiler source, decoder implementation, golden vector, test executable, PE verifier, RE-5 run, baseline change, or external toolchain was added or changed. No Windows runtime/decoder test was run in this documentation-only phase.
- Status: R2.1/R2.2 DESIGN DRAFT GENERATED / STATICALLY CROSS-CHECKED / OWNER ACCEPTANCE PENDING. R2.3-R2.7 remain pending. No owner acceptance is inferred from generation.
- Next: review R2.1/R2.2 contract decisions, then R2.3 feature-profile/vendor semantics; do not generate the schema before the remaining R2 semantic and provenance gates are closed.


## E.3.6.2-R2.1/R2.2 exact-head CI qualification - 2026-12-02

- Final R2.1/R2.2 design draft head before this status-only record: `40016f978e2bc261b9e91a34efcaace14bf74055`.
- Windows Actions run [46861178513](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46861178513) completed SUCCESS on that exact head. Windows job `143390568167`; Checkout, strict source-encoding verification, and the existing native compiler Stage 7A test step all completed successfully.
- Strict source-encoding checks: ASCII accepted; valid non-ASCII UTF-8 accepted; malformed UTF-8 rejected; UTF-8 BOM rejected; **31/31 repository files** valid UTF-8 without BOM.
- Existing Stage 7A suite: **23 passed, 0 failed** (8 positive, 12 negative, 3 machine-instruction presence checks). Combined workflow result PASS.
- Scope of this evidence is workflow/source-encoding qualification plus the pre-existing Stage 7A regression suite. It does **not** execute or validate the new decoder contract, JSON Schema, AMD64 decoder, golden corpus, or any native decoder implementation; those tests do not yet exist.
- Final draft artifact blob: `Docs/H4.0-E.3.6.2-R2.1-R2.2-Status-and-Boundary-Semantics.md` SHA `85dc49d5c03a01576d0f667706629f5299b5c790`. Decision record revision: `R2.1-R2.2-draft-2`.
- R2.1/R2.2 remain DESIGN DRAFT / OWNER ACCEPTANCE PENDING. R2.3-R2.7 remain open. No decoder, PE verifier, RE-5, frozen baseline, or reference-library changes; no PR merge or default-branch promotion.


## R2.1/R2.2 refinement - candidate extent distinction - 2026-12-02

- Refined the contract to distinguish a **syntactic `candidate_extent`** from an **architectural `instruction_length`**. The parser may know the full candidate byte extent even when the form is invalid or architectural validity is indeterminate; this is diagnostic evidence only and never authorizes stream advancement.
- Candidate extent states: `DETERMINED`, `INCOMPLETE`, `EXCEEDS_15`, `UNDETERMINED`. Only `DETERMINED` carries candidate length and exact bytes. `instruction_length` remains restricted to complete architecturally valid encodings and must match a determined candidate extent.
- Added cases for invalid-but-extent-determined, indeterminate-but-extent-determined, invalid-before-extent-determined, and overlength proof from 15 prefix bytes alone. Fifteen prefix bytes already prove no opcode can fit within the 15-byte ceiling; the decoder must not read offset 15. Decision record revision: `R2.1-R2.2-draft-3`.
- No executable decoder test or schema was created. Prior exact-head workflow evidence on revision 2 remains run [46861494335](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46861494335) at `e0a64c4e3f4857a752444b7680ce0ca0874b93d8`; the new refinement needs its own exact-head Windows workflow qualification.


## R2.1/R2.2 revision 3 exact-head Windows qualification - 2026-12-02

- Final R2.1/R2.2 draft revision: `R2.1-R2.2-draft-3`, exact design head `faf306f4bdd612a37db3c615ec00cb30301e9c33`.
- Added the separate syntactic `candidate_extent` dimension (DETERMINED / INCOMPLETE / EXCEEDS_15 / UNDETERMINED) so a parser can preserve a candidate byte span for diagnosis without asserting an architectural instruction length or authorizing stream advancement. Architecturally valid `instruction_length` remains distinct and is required to match a determined candidate extent.
- A 15-byte sequence consisting of prefixes already proves that no opcode can fit within the 15-byte architectural ceiling; it is classified as overlength without reading byte offset 15. Shorter prefix-only input remains truncated when a valid opcode could still fit within byte 15.
- Windows run [46862177705](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46862177705) passed on the exact design head: 31/31 source files valid UTF-8/no-BOM; Stage 7A 23 passed, 0 failed; all workflow steps succeeded. This run does not execute decoder behavior.
- No JSON Schema, semantic-validator implementation, golden vectors, Decoder A/B source, native decoder qualification or corpus freeze. R2.1/R2.2 remain DESIGN DRAFT / OWNER ACCEPTANCE PENDING.


## E.3.6.2-R2.3 session entry - 2026-12-02

- Starting HEAD: `a0fdf991fafcfbb4359b6524ca984171429968d0` on `audit/h4-e36-2-decoder-contract` (existing PR #128; remains open/draft/unmerged).
- Began R2.3 as a specification-only milestone. Generated the CPU feature-profile and vendor-variation design plus a companion evidence/mapping matrix.
- Defined reference architecture versus observed logical processor, VM guest, processor-set and fleet profile scopes; raw CPUID evidence requirements; PRESENT / ABSENT / UNKNOWN / NOT_APPLICABLE feature facts; vendor applicability; CPUID leaf/subleaf validation and leaf-specific maximum-subleaf semantics; versioned/composite feature predicates; conservative processor-set intersection; guest-visible CPUID; and independent OS-managed state context.
- Source cross-check uses Intel SDM Vol.1 253665-093US (September 2026 / current version 093), AMD64 APM Vol.1 24592 Rev3.24 (2025-08-08), Vol.2 24593 Rev3.44 (2026-03-06), and Vol.3 24594 Rev3.37 (2025-07-02). These are identified source revisions, not yet hash-pinned immutable source bytes; E.3.6.3-A remains responsible for exact bytes, change notices/errata, and SHA-256.
- Intel evidence examples include AVX10 base/version plus discrete-feature conjunctions (e.g. AVX10.1 AND VAES), CPUID leaf 07H max-subleaf validation, hybrid leaf 1AH identity only, XSAVE/XCR0 state gates and XFD. AMD evidence examples include guest CPUID consistency and AMD-specific LZCNT/ABM, XOP and TBM feature/encoding semantics.
- No CPUID collector, decoder implementation, formal JSON Schema, semantic test executable, golden vector, corpus freeze, compiler source, PE verifier, RE-5, baseline, or pinned reference library was changed. No external toolchain/dependency was introduced.
- Owner direction recorded: successful qualified runs are eligible for owner acceptance; this workflow can qualify repository integrity and existing Stage 7A regression only, not the unimplemented R2.3 semantic collector/evaluator. No claim of R2.3 executable validation is made.
- Next: R2.4 binary provenance and review lifecycle, then R2.5 canonicalization/address/invariant decisions; R2.6 schema and semantic validator only after the contract is closed; R2.7 cross-artifact consistency and acceptance.


## E.3.6.2-R2.3 exact-head workflow evidence - 2026-12-02

- R2.3 design head: `1c6ae64aa91628d7e9c5ed565a3fc0e5f33d99d0`; contract revision: `R2.1-R2.3-draft-2`.
- Windows Actions run [46866311467](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46866311467) completed SUCCESS on the exact design head. Windows job `143408513035`; Checkout, source encoding and Stage 7A all completed successfully.
- Source encoding: four validator regression cases passed; **32/32 repository files** passed UTF-8/no-BOM validation.
- Existing Stage 7A regression: **23 passed, 0 failed** (8 positive, 12 negative, 3 instruction-presence checks). All workflow steps successful; combined result PASS.
- This workflow does not execute the R2.3 CPUID profile or feature-expression semantics. There is no CPUID capture executable, semantic validator, JSON Schema, decoder implementation or golden-vector suite yet. R2.3 is a specification draft, not a runtime qualification.
- R2.3 artifacts: `Docs/H4.0-E.3.6.2-R2.3-CPU-Feature-Profile-and-Vendor-Variation.md`; companion mapping matrix `Docs/H4.0-E.3.6.2-R2.3-Feature-Profile-Evidence-Matrix.csv`. Decision record revision: `R2.1-R2.3-draft-2`.
- Owner instruction: successful qualification runs are eligible for owner acceptance. The exact-head Windows workflow result is recorded as PASS for repository integrity and the pre-existing Stage 7A suite; it is not misrepresented as semantic CPUID/decoder PASS.
- Preserved iced-x86 v1.21.0, Zydis v4.1.1, and Zycore v1.5.2 exact commits/tree identities. No source code, CPUID collector, decoder, schema, corpus, PE verifier, RE-5, baseline, Engine/IDE/game repo or external toolchain changed.
- Next: E.3.6.2-R2.4 - binary provenance and review/owner-acceptance lifecycle; then R2.5 canonicalization/address/invariant closure, R2.6 formal schema and positive/negative semantic validation, and R2.7 cross-artifact consistency.


## E.3.6.2-R2.4 exact-head Windows workflow evidence - 2026-12-02

- R2.4 design head: `a087c0ddb5419aab4317674e3358caf313c1524d`; contract revision: `R2.1-R2.4-draft-1`.
- Windows Actions run [46868880317](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46868880317) completed SUCCESS on the exact design head. Job `143417439763`; all workflow steps successful.
- Source encoding: ASCII, valid non-ASCII UTF-8 and BOM rejection regression checks passed; **33/33 repository files** passed UTF-8/no-BOM validation.
- Existing Stage 7A suite: **23 passed, 0 failed** (8 positive, 12 negative, 3 instruction-presence checks); combined result PASS.
- Qualification boundary: this workflow validates repository encoding and the existing Stage 7A compiler regression only. It does not execute a PE provenance extractor, source/binary hash verifier, section/RVA mapper, transformation-chain validator, review lifecycle validator, R2.4 schema, decoder or corpus. R2.4 remains a specification draft; executable provenance/lifecycle validation is deferred to R2.6.
- R2.4 artifact: `Docs/H4.0-E.3.6.2-R2.4-Binary-Provenance-and-Review-Lifecycle.md`, blob `b658f38d46835eae99aedb67afe7d2d8426a8d51`. Decision record revision `R2.1-R2.4-draft-1`.
- Pinned iced-x86 v1.21.0, Zydis v4.1.1 and Zycore v1.5.2 identities remain unchanged. No source implementation, decoder, corpus freeze, PE verifier, RE-5, baseline, other Sharnou repository, or prohibited toolchain changed.
- Next: R2.5 canonicalization, checked address arithmetic and semantic invariants; R2.6 formal schema and positive/negative/tampering semantic tests; R2.7 cross-artifact consistency and final E.3.6.2 acceptance.


## E.3.6.2-R2.5 - Canonicalization, checked address arithmetic and semantic invariants - 2026-12-02

**Disposition: R2.5 DESIGN DRAFT GENERATED / STATIC CONSISTENCY REVIEW PERFORMED / WINDOWS REPOSITORY WORKFLOW PASS / R2.5 SEMANTIC EXECUTION NOT RUN / OWNER REVIEW PENDING.**

- Starting HEAD: `4e902a4dfb541eb111f1f617b9ec9895c85fb8ca`.
- Design commit and tested design head: `83afc4b7046e42cd2f7f2b24a25aecb1992a016c`.
- Working branch: `audit/h4-e36-2-decoder-contract`; existing PR #128 remains OPEN / DRAFT / UNMERGED.
- New specification: `Docs/H4.0-E.3.6.2-R2.5-Canonicalization-Checked-Arithmetic-and-Invariants.md`; blob SHA-1 `9a2896732f5ab7726061db87cd20050d658ad6c1`.
- New invariant matrix: `Docs/H4.0-E.3.6.2-R2.5-Invariant-Matrix.csv`; blob SHA-1 `0a9524e9abb2a74f70af54321436df23bc31d3b5`. It contains 45 data invariants and 9 columns. The 37 unique reason-code entries used by the matrix are all represented in the specification.
- Updated architecture: `Docs/H4.0-E.3.6.2-Decoder-Architecture.md`; blob SHA-1 `4898ffcb5b8ae1170b4a68fe7787988af2733de2`.
- Updated decision record: `Docs/H4.0-E.3.6.2-Decision-Record.json`; blob SHA-1 `95ce4ec2e9c3646783b93e89668add2b245188e3`.
- Updated development plan: `Docs/AI-DEVELOPMENT-PLAN.md`; blob SHA-1 `ae176a545238def4a97dd6a0ed2a71042b5b8c5e`.
- Contract revision: `R2.1-R2.5-draft-1`.

### R2.5 decisions and static review

- Adopted SHARNOU-JCS-1 based on RFC 8785, with strict UTF-8/no-BOM input, duplicate-key rejection, deterministic JCS object-property ordering, field-specific array ordering and exact record-hash payload/domain separation.
- Distinguished canonical record digests from raw artifact SHA-256 and Git object identities. Canonicalized byte strings, fixed-width u64/u32 values, SHA-256 text, signed decimal values, timestamps and stable reason-code identifiers.
- Defined checked mathematical arithmetic without silent wrap, overflow or truncation. Sequential next-address uses instruction address plus exact instruction length. Relative branch and RIP-relative computations remain distinct. Address canonicality is separate from numeric representability.
- Defined fail-closed PE RVA/file-offset/preferred-VA mapping using checked half-open ranges, unique raw-backed mappings, actual file bounds and explicit preferred/runtime VA distinctions. Virtual zero-fill is not file-backed.
- Joined R2.1/R2.2 decode-state and byte-boundary rules, R2.3 CPU/vendor feature profiles and three-valued expressions, and R2.4 raw artifact provenance, extraction/transformation lineage, exact CI binding and append-only owner-decision lifecycle.
- Added the 26-case contradiction catalogue and a 45-row invariant matrix. It explicitly covers missing/mismatched instruction lengths, fabricated next addresses, address overflow, contradictory PE mappings, extracted/source hash mismatch, stale or missing owner events, lineage defects and feature-profile scope confusion.
- Static checks: decision JSON parses; matrix has 45 rows and 9 consistent columns; all 37 matrix reason codes appear in the spec; architecture links to both new R2.5 artifacts; plan includes the milestone. New R2.5 specification and matrix are ASCII with no BOM/NUL.

### Exact-head Windows workflow evidence

- Windows run [46887144284](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46887144284), exact design head `83afc4b7046e42cd2f7f2b24a25aecb1992a016c`, job `143481167059`: SUCCESS.
- All required steps completed successfully: Checkout, source-encoding verification and existing Stage 7A control-flow tests.
- Source-encoding regression: 4/4; repository files: 34/34 valid UTF-8/no-BOM.
- Existing Stage 7A regression: 23 passed, 0 failed (8 positive runtime cases, 12 negative diagnostic cases, 3 instruction checks). Combined workflow result PASS.
- **Qualification boundary:** this workflow does not execute the R2.5 JCS implementation, canonical record hashing, PE mapper, feature evaluator, provenance verifier, lifecycle validator, semantic invariant matrix or decoder. R2.5 semantic execution remains NOT RUN; this is repository integrity plus existing Stage 7A evidence only.

### Preservation and next gate

- iced-x86 v1.21.0, Zydis v4.1.1 and Zycore v1.5.2 exact pins remain unchanged.
- No compiler source, decoder, schema, validator, vector corpus, corpus freeze, PE verifier, RE-5, baseline, prohibited toolchain, Engine/IDE/Game repository or default branch changed.
- Sole-owner governance is preserved. No second human reviewer is claimed; same-person authorship/review is not represented as independent human review. Owner acceptance must bind to the exact record digest and evidence-set identity.
- **Next:** E.3.6.2-R2.6 - strict schema, canonicalization and executable semantic validator, with positive/negative/boundary/malformed/tampering/overflow/provenance/lifecycle cases; then R2.7 cross-artifact consistency and final E.3.6.2 owner-acceptance gate. E.3.6.3-A official manual-byte/errata pinning and corpus derivation remain gated. Decoder A/B and corpus freeze remain prohibited.


## R2.5 status correction and R2.6 start - 2026-12-02

The previous wording "OWNER-ELIGIBLE FOR REVIEW" is withdrawn. The user has explicitly said they cannot review the contract until a native Sharnou .EXE is available. Do not ask for owner review or acceptance while that condition remains unmet. This is a workflow preference, not a claim that a .EXE already exists.

R2.5 remains DESIGN DRAFT / WINDOWS REPOSITORY WORKFLOW PASS / SEMANTIC EXECUTION NOT RUN. The two R2.5 Windows runs only checked encoding and existing Stage 7A (23/23); they did not execute R2.5 semantic rules.

R2.6 milestone plan is generated at the next commit. It defines a strict schema and executable contract validator using Windows PowerShell 5.1 and inbox .NET Framework APIs. The validator itself does not require SharnouCompiler.exe. When its runner script is implemented and committed, the user can optionally run it on Windows with:
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File .\Tests\Test-R2.6.ps1
from the repository root. This command is not available until that script exists. It tests the contract validator, not the Sharnou compiler product.

Owner review is DEFERRED UNTIL NATIVE SHARNOU EXECUTABLE IS AVAILABLE. R2.6 implementation and Windows execution have not started/passed. No decoder, corpus freeze, PE verifier, RE-5 or toolchain-policy changes.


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


## R2.6 validation-matrix coverage correction - 2026-12-02

A coverage audit found that the first R2.6 matrix had 54 general cases but did not yet provide one explicit negative fixture row for each of the 45 R2.5 invariant IDs. This is corrected in the expanded matrix at the current follow-up commit: 99 data rows total, consisting of the original 54 coverage rows plus 45 additional mapped-negative rows, one each for CAN-001 through CAN-045. Each mapped row carries the R2.5 invalid condition and exact reason code. This corrects the traceability gap before implementation. No R2.6 validator or fixtures have been implemented or executed.


### R2.6 matrix traceability correction and Windows evidence - 2026-12-02

- Expanded R2.6 validation matrix to 99 data rows and 8 columns.
- The 45 additional negative rows map one-to-one to every R2.5 invariant CAN-001 through CAN-045; each preserves its original invalid condition and expected reason code.
- Static checks confirmed 99 data rows, consistent 8-column shape, 45 unique mapped invariant IDs, and inclusion of CAN-045.
- Exact-head Windows run [46892411399](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46892411399), commit 04e8323ab59b13be780773d4a8c42253bd3a5682: PASS; source encoding 4/4; repository files 35/35 valid UTF-8/no-BOM; Stage 7A 23/23; all workflow steps successful.
- This Windows run executes repository encoding and existing Stage 7A only. It does not execute the R2.6 validator or fixtures; R2.6 implementation remains NOT STARTED.
- Owner review remains deferred until native Sharnou executable availability, as explicitly requested. No review request is made.


## R2.6.1 schema v1.0.0 generated - 2026-12-02

- Starting branch/head: `audit/h4-e36-2-decoder-contract` / `772eaac2b1d1f1d8924f2bdcbfebd7968194cf37`.
- New schema: `Schemas/E3.6.2/normalized-amd64-record.schema.json`; schema ID `SHARNOU.E3.6.2.NORMALIZED_AMD64_RECORD`, version `1.0.0`, declared Draft 2020-12, contract `R2.1-R2.5-draft-1`.
- New design record: `Docs/H4.0-E.3.6.2-R2.6.1-Strict-Normalized-AMD64-Record-Schema.md`.
- Static generation audit: JSON parse; 30 object schemas closed; all required properties declared; 18 local references resolved; keyword inventory checked against the planned subset. No Python, Windows or external JSON Schema execution occurred.
- User confirmed Python 3.13 is installed and agreed to continue with the proposed standard-library implementation. R2.6 host plan changes from PowerShell 5.1 to Python 3.13 standard library, isolated with `python -I -S`; no package installation/download. This is contract-validator tooling only, not the Sharnou compiler.
- The actual parser, schema-subset validator, canonicalizer, semantic validator, fixtures and runner remain NOT IMPLEMENTED / NOT RUN. Existing R2.6 Windows runs do not qualify this schema.
- PR #128 remains OPEN / DRAFT / UNMERGED. No new PR, merge, decoder, corpus freeze, PE verifier change, RE-5, baseline replacement, or reference-library changes.
- Owner review remains deferred until a genuine native Sharnou executable is available, per user direction.
- Next: R2.6.2 strict Python parser, duplicate-key rejection, schema-subset validation and SHARNOU-JCS-1 canonicalization against this exact schema version.


### R2.6.1 exact-head Windows repository workflow - 2026-12-02

- Schema commit: `dfdfda17f4b68efbcbf97d6c53afd56c2c21db86`; schema blob: `f76582cdb6ed0895a6fab1d36a0229cd8b81e90f`; schema size 52,870 UTF-8 bytes.
- Design note blob: `488f132982b10e009207893d99798935e2f446ed`.
- Exact PR head run [46897746706](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46897746706): SUCCESS; run head SHA equals `dfdfda17f4b68efbcbf97d6c53afd56c2c21db86`; Windows Server 2025 x64; source encoding 4/4; repository scan 36/36 UTF-8/no-BOM; existing Stage 7A 23/23; all workflow steps successful.
- The PR workflow checked out synthetic merge commit `4fdd852c7e5452e4a2c113d397a2a445581ad320` (base `0204cdb41d9b5c05e8cb413c9b36c843b21d9d24` plus exact PR head above). This is PR-head CI evidence, not a branch-only push run.
- Qualification boundary: the workflow does not execute the new schema, Python validator, parser, canonicalizer, semantic invariants or R2.6 fixtures. R2.6.1 remains schema draft / static audit only; R2.6.2 is not started.
- PR #128 remains OPEN / DRAFT / UNMERGED. No new PR, merge, decoder, corpus freeze, PE verifier, RE-5, baseline or toolchain change. Owner review remains deferred until native Sharnou executable availability.


## R2.6.2 implementation source generated - 2026-12-02

- Starting HEAD: `ad55d5b58bbb3d106f93fd3976d19d6c3564436e`; branch `audit/h4-e36-2-decoder-contract`.
- R2.6.2 source: `Tools/R2_6/contract.py`; tests: `Tests/R2_6/test_r2_6_2.py` (35 unittest cases); specification: `Docs/H4.0-E.3.6.2-R2.6.2-Strict-Parser-Schema-Subset-and-JCS.md`.
- Parser design: strict UTF-8 bytes, BOM/NUL rejection, duplicate-key rejection before dictionary creation, escaped-NUL/lone-surrogate rejection, strict JSON syntax, safe integer-only numeric domain, and rejection of fractions/exponents/non-finite/-0/unsafe integers.
- Canonicalizer: SHARNOU-JCS-1 UTF-16 code-unit key order, stable array order, compact UTF-8 and R2.5 domain-separated record digest.
- Schema validator: explicit 21-keyword subset; rejects unsupported keywords and non-closed objects; local refs only; type/enum/const/pattern/bounds/required/items/unique checks.
- Schema input remains v1.0.0 blob `f76582cdb6ed0895a6fab1d36a0229cd8b81e90f`.
- Status: SOURCE GENERATED / STATIC REVIEW ONLY / PYTHON EXECUTION NOT RUN / WINDOWS EXECUTION NOT RUN. No R2.6.2 PASS or R2.5 invariant closure is claimed.
- User's Python 3.13 installation is the intended host; no package installation or download. R2.6.5 will add the isolated runner and CI invocation.
- Owner review remains deferred until a native Sharnou executable is available. PR #128 remains open/draft/unmerged.
- Next: execute the 35-case suite on Python 3.13, repair failures, then R2.6.3 semantic validator.


### R2.6.2 Windows runner preflight findings - 2026-12-02

Two initial integration failures are preserved:
1. Run [46900900199](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46900900199) stopped in source-encoding validation because PowerShell's mandatory byte-array parameter rejected valid zero-byte `__init__.py` files. Fixed with `AllowEmptyCollection`, an explicit empty-input regression, and adding `.py` files to the scan.
2. Runs [46901075983](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46901075983) and [46901293053](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46901293053) passed the source scan but stopped before Python tests because the Windows Server 2025 runner exposes Python 3.12.10 while the initial minimum was 3.13. No package installation/download was attempted.

The implementation uses no Python 3.13-only syntax or API. The supported minimum is corrected to Python 3.12; the user's Python 3.13 remains supported. The current branch also gained a push trigger for `audit/h4-e36-2-decoder-contract`; that owner-side workflow change is preserved. Next exact-head run must execute the 35-case R2.6.2 suite and Stage 7A.


## R2.6.2 exact-head Windows execution PASS - 2026-12-02

- Final tested head: `23060a4aebc954ad4000b6b1093ce2132304c07b`.
- Workflow [46902198847](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46902198847): SUCCESS; exact PR head; Windows Server 2025 x64.
- Python runner completed all 35 R2.6.2 tests: 35 passed, 0 failed.
- Source encoding: 5/5 regression cases; 42/42 repository files valid UTF-8 without BOM, including Python files and zero-byte package markers.
- Existing Stage 7A: 23 passed, 0 failed. All workflow steps successful.
- Preserved failed-run history: 46900900199 (zero-byte PowerShell byte-array binding); 46901075983 and 46901293053 (initial Python 3.13 floor vs runner 3.12.10); 46902025221 (intermediate runner referenced MIN_PYTHON before its definition/import). Root causes were corrected; the latest exact-head run passed.
- R2.6.3 semantic validator and R2.6.4 fixture corpus remain NOT IMPLEMENTED. No CAN-001..CAN-045 closure is claimed.
- Owner review remains deferred until native Sharnou executable availability. PR #128 remains open/draft/unmerged.


## R2.6.3.4 exact CI qualification and lifecycle binding - 2026-12-02

**Disposition: IMPLEMENTED / EXACT-HEAD WINDOWS CI PASS / R2.6.4 FIXTURE CORPUS NOT YET QUALIFIED.**

- Starting HEAD: `3767bd49d22d1bf4b3f22e37d1163a1ffa3f2314`.
- Implementation commit: `ab21d0fb3624a993221f03b6ed1a2bf9f3acd186`.
- Changed implementation: `Tools/R2_6/semantic.py`; regression tests: `Tests/R2_6/test_r2_6_3.py`; contract update: `Docs/H4.0-E.3.6.2-R2.6.3-Executable-Semantic-Validation.md`.
- Exact-head PR Windows run [46910944516](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46910944516): SUCCESS on exact head `ab21d0fb3624a993221f03b6ed1a2bf9f3acd186`; Windows Server 2025 x64; R2.6 suite 120/120; source-encoding regressions 5/5; repository scan 45/45 UTF-8/no-BOM; Stage 7A 23/23; all required workflow steps successful.
- R2.6.3 suite increased from 60 to 70 tests; R2.6.2 remains 50 tests. Combined R2.6 runner total is 120.
- New exact qualification binding compares repository, source/head SHA, workflow path/blob, run/attempt/job, runner identity, command, test suite identity/hash, step conclusions/counts, result artifact identities and evidence hashes. Failed run/steps are rejected. OWNER_ACCEPTED history must bind exactly the same evidence hash list as the CI context.
- Deferred evidence now makes `ValidationReport.passed` false. DRAFT records may retain deferred checks, but they are not reported as qualified passes.
- Ten new regression tests cover exact CI context, missing context, head/workflow mismatch, failed run/step/count, result-artifact mismatch, owner evidence-set binding and history-chain tampering.
- This does not prove the caller-supplied CI metadata is cryptographically authentic; no implicit network access or signature verification is performed.
- The 99-row matrix and 45/45 CAN traceability are planning coverage only. Do not claim all 45 invariants have independent fixture cases until R2.6.3.5/R2.6.4 completes the test-to-invariant audit and fixture suite.
- No Decoder A/B, golden corpus freeze, PE verifier, RE-5, baseline, pinned reference, external toolchain, compiler promotion, PR merge or default-branch change.
- PR #128 remains OPEN / DRAFT / UNMERGED. Owner review remains deferred until a genuine native Sharnou executable is available.

**Next:** R2.6.3.5 semantic integration and invariant-to-test coverage audit; then R2.6.4 executable fixture corpus covering the 99-row matrix and all 45 mapped negative invariants.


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


## R2.6.3.5 — Semantic integration and CAN invariant coverage qualification (2026-12-02)

**Disposition: IMPLEMENTED / SOURCE-HEAD WINDOWS CI PASS / 45-ROW TRACEABILITY AUDIT PASS.**

- Qualified implementation/test candidate: `f41bf8f34884ba6fb65f94cc642f4ffc42e0b6a1`.
- Exact-head Windows Server 2025 x64 workflow [46920307005](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46920307005): SUCCESS.
- Integrated Python suite: 146/146 passed (R2.6.2 50; R2.6.3 semantic suite 91; R2.6.3.5 coverage audit 5).
- Source encoding regressions: 5/5 passed; repository scan: 46/46 files valid UTF-8 without BOM.
- Existing Stage 7A control-flow suite: 23/23 passed; all required workflow steps succeeded.
- `Docs/H4.0-E.3.6.2-R2.6.3.5-Invariant-Test-Coverage.csv` maps CAN-001..CAN-045 in exact order, each with negative test method(s), expected reason code(s), positive acceptance control, responsible layer and EXECUTABLE_LINKED status.
- `Tests/R2_6/test_r2_6_3_5_coverage.py` is integrated into `Tests/Test-R2.6.py`; five audit tests enforce invariant ordering/uniqueness, canonical reason-code agreement, existence and code assertions for negative tests, positive-control assertion presence, and complete row metadata.
- Semantic repairs include canonical bytes/hash reason normalization, fixed-width address reason normalization, pending-relative-target diagnostic ordering, duplicate feature operand rejection, processor-set UNKNOWN handling, missing OS-state evidence fail-closed behavior, transformation-parent order/digest binding, duplicate transformation-child rejection, lifecycle history mutation detection, and guest CPUID-scope acceptance/rejection tests.
- Preserved qualification failures: run [46919471124](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46919471124) (three failures) and run [46920086596](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46920086596) (two failures); their root causes were repaired before successful run 46920307005.
- Audit report: `Docs/H4.0-E.3.6.2-R2.6.3.5-Invariant-Test-Coverage-Audit.md`.
- PR #128 remains OPEN / DRAFT / UNMERGED. No review, merge, default-branch update, decoder implementation, golden-corpus freeze or RE-5 authorization.
- R2.6.4 remains a separate next gate for executable fixtures across the 99-row matrix. R2.6.3.5 traceability is not a substitute for that corpus.
- The successful run above qualifies the source/test candidate commit shown above. Any later status/documentation-only commit must be checked against its own final branch head before claiming final repository-head CI qualification.


## R2.6.4 — executable 99-row validation fixture corpus qualified (2026-12-02)

**Disposition: IMPLEMENTED / EXACT-HEAD WINDOWS CI PASS.**

- R2.6.4 starting HEAD: `8d3a8f1c9d55eb7f27326855ff1e49106b49a46b`.
- Final tested PR HEAD: `cc77163c120e67ac9a6f81e16c510f813489eecc`.
- Exact-head Windows Server 2025 x64 run [46924966227](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46924966227): SUCCESS; all required workflow steps succeeded.
- Integrated `python -I -S Tests/Test-R2.6.py`: **168/168 passed, 0 failed, 0 skipped** (R2.6.2 50; R2.6.3 92; R2.6.3.5 coverage audit 5; R2.6.4 fixture/corpus suite 21).
- Source encoding regressions: 5/5; repository scan: 49/49 files valid UTF-8 without BOM; Stage 7A: 23/23.
- Windows PowerShell 5.1 fixture-host invocation passed.
- The authoritative 99-row matrix is bound by `Tests/R2_6/fixtures/r2_6_4/fixture-manifest.csv` to executable test methods, expected outcomes/reason codes, positive controls and recipes. The audit tests validate row order/identity and matrix parity, executable test references, positive assertions, exact negative reason assertions, and all 45 CAN mappings.
- Ten deterministic byte vectors are present in `Tests/R2_6/fixtures/r2_6_4/supported-instruction-vectors.json`; they test normalized-record consistency and independent record digests, not a Sharnou decoder.
- `Tools/R2_6/fixture_harness.py` tests accept exit 0, expectation mismatch exit 4, unsupported required capability exit 3 and repeat-run deterministic JSON. The PowerShell 5.1 host test invokes it on Windows.
- Preserved failed R2.6.4 prequalification [46924407972](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46924407972): canonicalizer reference error across ten vector subtests; integer schema-bound reason normalization; positive-only manifest row audit handling. These defects were repaired before the exact-head PASS.
- Audit report: `Docs/H4.0-E.3.6.2-R2.6.4-Executable-99-Row-Fixture-Corpus.md`.
- R2.6.4 qualifies validation fixtures only; no Sharnou decoder was run or qualified. No Decoder A/B, frozen decoder corpus, PE verifier promotion, RE-5, compiler promotion, PR merge or default-branch update.
- PR #128 remains OPEN / DRAFT / UNMERGED. Owner review remains deferred until a genuine native Sharnou executable is available.

**Next dependency gate:** R2.7 cross-artifact consistency across the E.3.6.2 architecture, R2.1–R2.6 specifications, schema, 99-row matrix, fixture manifest, validators, pinned reference identities, decision record and evidence package.


## R2.7.1 — Contract Identity & Fixture Exit-Code Reconciliation — 2026-12-02

**Disposition:** IMPLEMENTED IN SOURCE / WINDOWS EXACT-HEAD QUALIFICATION PENDING.

- Starting PR head: `bccada53dc814a8af49f9ac9751f83ac8adcf6ff`.
- Added R2.7 plan: `Docs/H4.0-E.3.6.2-R2.7-Cross-Artifact-Consistency-Audit.md`.
- Added R2.7.1 report: `Docs/H4.0-E.3.6.2-R2.7.1-Contract-Identity-and-Exit-Code-Reconciliation.md`.
- Fixed `Tools/R2_6/fixture_harness.py`: stable explicit mapping now returns 3 for validator internal errors and unsupported required capabilities; 4 for fixture expectation mismatches and unknown fixture/test-harness failures. Unknown error classes default fail-closed to 3.
- Added regression coverage in `Tests/R2_6/test_r2_6_4_fixtures.py` for injected validator exceptions (3) and unknown fixture IDs (4).
- Added separate `Tests/R2_7/test_r2_7_1.py` and isolated runner `Tests/Test-R2.7.py`. The cross-artifact suite checks schema 1.3.0 identity/consumers/decision, 99-row matrix-to-manifest parity, all 45 CAN identity mappings, pinned iced-x86/Zydis/Zycore identities, and exit-code categories.
- Added an R2.7.1 step to `.github/workflows/stage7a-control-flow.yml`, after R2.6 and before Stage 7A. R2.6's existing runner remains a separate test target.
- Corrected the schema description to version 1.3.0 (description-only; no structural field, schema ID, enum, version const or validator keyword change). Reconciled the R2.6.2 forward schema reference to 1.3.0 and clarified exit-code semantics in the R2.6 specification/report.
- Reconciled the decision record: current schema identity/revision, documented 1.0.0→1.1.0→1.2.0→1.3.0 history, R2.6.4 qualified state, and R2.7.1 in-progress state.
- Prior R2.6.4 evidence remains historical: commit `bccada53dc814a8af49f9ac9751f83ac8adcf6ff`, Windows run [46925422588](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46925422588), R2.6 168/168, encoding 5/5, repository 50/50 UTF-8/no-BOM, Stage 7A 23/23. It does not qualify R2.7.1 changes.
- The new branch commits are not yet qualified by Windows CI at this point in this record. Do not claim R2.7.1 PASS until a run on the exact final head and its logs are inspected.
- PR #128 remains OPEN / DRAFT / UNMERGED. Owner review remains deferred until a genuine native Sharnou executable exists. No Decoder A/B, frozen decoder corpus, PE verifier promotion, RE-5, compiler promotion, or default-branch update.

**Next:** exact-head Windows qualification for R2.7.1; then R2.7.2 architecture-to-contract-to-schema crosswalk.


### R2.7.1 first Windows attempt — preserved failure and repair

- Run [46932730105](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46932730105), exact head `1a104786a60752f972f8ef8820d83cb3eea01ffb`: R2.6 completed 170/170; R2.7.1 executed 9 tests with 7 passed and 2 failed.
- The two failures were brittle test expectations: one asserted the wrong exact prose fragment for the decision-record status; the other omitted the period in the code-3 markdown table cell. The underlying process exit tests, reference-pinning test, and matrix/CAN cardinality test passed.
- Corrected both assertions in commit `0279f077ef5db13641acb82e7e2b490a65f3632f`. Preserve run 46932730105 as a failed prequalification attempt; a new exact-head run is required.

### R2.7.1 corrected candidate — exact-head Windows PASS

- Candidate source/status head: `75766b8670830c7a8ee6abf1258492de6a9b6f54`.
- Exact-head Windows Server 2025 x64 run [46932818353](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46932818353): SUCCESS; job `windows-stage7a` ID `143646188050`; all workflow steps succeeded.
- R2.6 integrated suite: **170/170 passed, 0 failed, 0 skipped**. The prior R2.6.4 baseline was 168/168; this branch adds two regression cases for internal-validator-error exit 3 and unknown-fixture exit 4.
- R2.7.1 cross-artifact suite: **9/9 passed, 0 failed**.
- Source encoding: **5/5**; repository: **55/55 UTF-8 without BOM**; Stage 7A: **23/23**.
- The existing PowerShell 5.1 fixture-host regression passed in the integrated R2.6 suite.
- Earlier failed R2.7.1 run [46932730105](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46932730105) remains preserved: R2.6 170/170; R2.7.1 7/9 due two brittle assertion expectations. Corrected in commit `0279f077ef5db13641acb82e7e2b490a65f3632f`.
- Final report records the failure and successful candidate. Documentation/status head `2d0ddcbf2af89751c9831de5c33666835d777645` then passed exact-head Windows run [46933011040](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46933011040). The subsequent decision-record status commit must receive its own exact-head workflow result.
- **R2.7.1 candidate implementation is qualified.** Full R2.7 remains open; next R2.7.2 is architecture-to-contract-to-schema crosswalk.


## R2.7.2 — Architecture-to-Contract-to-Schema Crosswalk generated (2026-12-02)

**Disposition:** GENERATED / MACHINE-CHECKABLE / EXACT-HEAD WINDOWS QUALIFICATION PENDING. Do not mark R2.7.2 qualified until the final branch-head Windows workflow and all required steps are inspected.

- Primary crosswalk: `Docs/H4.0-E.3.6.2-R2.7.2-Architecture-Contract-Schema-Crosswalk.json`; flat CSV: `Docs/H4.0-E.3.6.2-R2.7.2-Architecture-Contract-Schema-Crosswalk.csv`; review report: `Docs/H4.0-E.3.6.2-R2.7.2-Crosswalk-Report.md`.
- Crosswalk contents: **86 rows** — 41 high-level requirement rows spanning R2.1–R2.5 plus CAN-001..CAN-045, each with schema pointers, validator-function mappings, reason codes, and executable regression bindings where applicable.
- Each CAN invariant has a corresponding R2.6.3.5 coverage row and R2.6.4 fixture-manifest row. The existing 99-row matrix is not changed.
- Added `Tests/R2_7/test_r2_7_2.py` to check source Git blob identities, JSON Schema pointer existence, validator function existence, expected reason-code identity, fixture/test-method links and preservation of the 99-row manifest.
- `Tests/Test-R2.7.py` now combines the R2.7.1 and R2.7.2 suites. The existing Windows workflow invokes this combined runner after the separate R2.6 test step.
- Recorded, rather than concealed, gaps: physical native-decoder read-bound proof; live CPUID collection; frozen complete Intel/AMD mapping and manual byte/errata package; missing raw artifact/tool/source bytes; runtime load-base and prior-record resolution; trusted external lifecycle-history anchor; CPU-profile-local digest decision; standalone reason-code registry (R2.7.3); and full Draft 2020-12 conformance (not claimed).
- Decoder A/B remain unimplemented; golden corpus remains unfrozen; PE verifier promotion, RE-5, compiler promotion, owner review and acceptance remain separate gates. Native Sharnou executable is not established by these Python contract tests.
- PR #128 remains OPEN / DRAFT / UNMERGED. No merge, default-branch update, toolchain install, package resolution or pinned iced-x86/Zydis/Zycore change.

**Next dependency:** qualify this exact final R2.7.2 branch head on Windows, repair every demonstrated failure, and only then start R2.7.3 — Reason-Code Registry & Fixture Coverage Closure. Full R2.7 remains incomplete.


### R2.7.2 candidate exact-head Windows qualification — PASS (2026-12-02)

- Candidate tested head: `105366f68875f75e27cbca45d83ee71d2e0b252f`.
- Windows workflow [46972254637](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46972254637), run #839, completed **SUCCESS** on Microsoft Windows Server 2025 / `windows-2025-vs2026`; job `windows-stage7a` ID `143789909250`.
- R2.6: **170/170**; combined R2.7.1 + R2.7.2: **22/22** (R2.7.1 9/9; R2.7.2 13/13); encoding regressions 4/4; repository encoding 57/57 UTF-8/no-BOM; Stage 7A 23/23; all workflow steps passed.
- The R2.7.2 log explicitly shows each of the 13 new checks passing: exact source blob hashes, 86-row crosswalk integrity, all schema pointers, validator symbol links, reason-code/coverage parity, test-method existence and 99-row fixture-manifest preservation.
- This run is candidate-head evidence only. The later report/plan/decision/status commits require exact-head requalification; do not let them inherit run 46972254637.
- R2.7.2 has not authorized decoder implementation, corpus freeze, PE verifier promotion, RE-5, compiler promotion, owner review, PR merge or default-branch update. PR #128 remains OPEN / DRAFT / UNMERGED.

**Current next action:** exact-head Windows requalification of the final documentation/evidence head. After that gate passes, R2.7.3 — Reason-Code Registry & Fixture Coverage Closure.


## R2.7.3 — Candidate exact-head Windows PASS (2026-12-02)

**Disposition:** R2.7.3 candidate source/test workflow PASS; final status/documentation head requalification pending; owner acceptance pending.

- Candidate tested head: `fd60c7128ec105b29364559dc04d39e1b72a945d`.
- Windows workflow [46977189793](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46977189793), run #912: SUCCESS on Microsoft Windows Server 2025 / `windows-2025-vs2026`, job `windows-stage7a` ID `143807874198`.
- R2.6 suite 170/170; combined R2.7.1 + R2.7.2 + R2.7.3 77/77; repository encoding scan 60/60 UTF-8/no-BOM; Stage 7A 23/23; all required steps successful.
- R2.7.3 registry: 70 namespaced validation/deferred IDs, four separate CLI/harness errors, 99 fixture rows, 45 CAN invariant rows, and an executable test-method reference for each reason identifier. Exact source blob verification is Git-object based.
- Non-DRAFT lifecycle promotion diagnostics now include sorted unresolved deferred-check identifiers, without converting deferred evidence into a PASS.
- Physical-read boundary protocol updated: PAGE_NOACCESS guards plus calibrated one-byte DR0–DR3 read/write watchpoints for exact in-page quarantine bytes, allowing a full 0..15 length × 16-alignment matrix. The 16..64-byte adapter path watches all bytes from offset 15 through the caller length and verifies the actual ABI length is `min(request_bytes,15)`.
- The hardware watchpoint calibration and guard-page suite remains NOT EXECUTED: actual Sharnou Decoder A and Decoder B exports are absent. This remains a hard native gate, not covered by R2.7.3 Python CI.
- PR #128 remains OPEN / DRAFT / UNMERGED. No Decoder A/B, golden corpus freeze, PE verifier promotion, RE-5, compiler promotion, owner acceptance, merge or default-branch update.

**Next:** exact-head Windows requalification of the final report/decision/session updates. After that pass, R2.7.4 — Reference & Provenance Identity Reconciliation, followed by R2.7.5 — Evidence-Binding and Closure Audit.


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


## R2.7.5 final exact-head qualification and R2.7.6 synchronization — 2026-12-03

- R2.7.5 qualified on exact head `8593a6c4dceac160eb9ffd2fb5c1f6e9120fd0f6`, root tree `c8f902c8a66abe4ff49e6df5b576e8cef010f61c`, Windows push run [46986032898](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46986032898), job `143839867865`. PR-triggered same-head confirmation [46986043111](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46986043111), job `143839905415`, also succeeded.
- Exact results: R2.6 170/170; R2.7.1–R2.7.5 112/112; encoding 5/5; repository 65/65 UTF-8/no-BOM; Stage 7A 23/23; evidence writer bound 74 unique tracked source/evidence files; all eight required steps succeeded.
- Artifact 15661871746 ZIP SHA-256 `f19498267ad85f8ce99d1ceb1c97541ac0147f15cc246084b9dabadc492573c8`; embedded JSON SHA-256 `7e9319ecfe5d2f5ee4bc2542989e4e8cfcc9c1698308f13ec0bf1b6c7480420e`. The exact JSON was mirrored in compressed form under `Evidence/H4.0/E3.6.1/R2.7.6/`; numeric job identity was resolved after the run and retained in the R2.7.6 record.
- R274-D-001 CLOSED by 8/8 canonical Git blob SHA-256 matches; R274-D-002 CLOSED by exact regeneration of all three recursive inventories.
- Generated R2.7.6 final evidence-register synchronization, added ten historical-evidence regression tests, included them in the combined R2.7 runner, and updated workflow stage labels/evidence schema.
- R2.7.6 exact-head Windows qualification is required on its resulting commit. Full R2.7 and E.3.6.2 remain INCOMPLETE pending owner acceptance. Native Decoder A/B physical-read testing remains NOT EXECUTED / NOT QUALIFIED. No PR merge, default-branch promotion, decoder implementation, PE verifier change, RE-5 execution or toolchain exception.
- Immediate next milestone after R2.7.6 exact-head qualification: E.3.6.2 owner-review disposition; only then advance E.3.6.3-A official AMD/Intel document byte pinning, followed by strict vector-schema hardening and corpus derivation. E.3.6.3 remains preparation-only until predecessor acceptance.


## R2.7.6 failed exact-head prequalification — root cause isolated — 2026-12-03

- Run [46990420469](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46990420469), head `9e56af6329e30a6a7fbb9083f195e1a1b0ce842b`, job `143855611291`, is preserved as a failed prequalification. R2.6 passed 170/170; R2.7 ran 122 tests and failed 17 assertions in the cross-artifact step; native Stage 7A and artifact generation were consequently skipped.
- Failure set: four stale source-blob assertions in R2.7.2, four in R2.7.3, eight resulting R2.7.5 cross-binding assertions, and one writer diagnostic wording assertion. The ten new R2.7.6 tests passed.
- The corrective commit refreshes four Git blob identities in both R2.7.2/R2.7.3 registries while preserving previous IDs in explicit history, and restores the stable diagnostic prefix. No schema/semantic/compiler/decoder defect was proven.
- Complete exact-head Windows requalification is still required. Keep PR #128 open/draft/unmerged and all decoder/native promotion gates closed.


## 2026-12-03 — R2.7.6 final qualification and DPRB-PROTOCOL-2 repair campaign

- R2.7.6 qualified on exact HEAD 61f4d3fbfe062cbc6bbb268feb4a0ce80f5977a4, tree a3707d004f11352329f7d403aa4f606c801711a6: Windows push run 46990968374 / job 143857523404, same-head PR confirmation 46990974571 / job 143857546808.
- Final gates: R2.6 170/170; R2.7.1–R2.7.6 122/122; source encoding 5/5; repository 67/67 UTF-8/no-BOM; Stage 7A 23/23; evidence source inventory 78 unique paths; all eight required workflow steps and artifact upload succeeded.
- Artifact ID 15662564462; ZIP SHA-256 436ac28f14abffb3c5d25161175d7e78f4ef2808f50d67308eccb4a67a32bd29; embedded JSON SHA-256 b8a21a9a3fc419ec8b241514f68773897a4d25806a04e9971a7aa97c36ef980c. Durable JSON/report now record the exact pass and preserve the failed prequalification as historical evidence.
- Static source review: sh_memory_byte_at and sh_asset_read_byte are bounded scratch/file helpers, not decoder entry points. No caller-span decoder ABI exists in the inspected compiler source.
- DPRB-PROTOCOL-2 corrects an actual test-protocol gap: PAGE_NOACCESS alone does not prove the exact caller request end when readable page padding remains. The revised test watches the request-end quarantine for request lengths 0..64 and all pointer alignments, separately from the 15-byte architectural-window-excess sweep. Two registry-backed static regressions were added; no native memory read was executed.
- Next: exact-head Windows qualification of R2.7.7 source/protocol changes, then E.3.6.2 owner disposition and E.3.6.3-A official AMD/Intel PDF-byte and errata pinning. E.3.6.3 corpus freeze and Decoder A/B remain gated.
- No Decoder A/B implementation, native physical-read PASS, corpus freeze, PE-verifier promotion, RE-5 execution, compiler promotion, default-branch update or PR merge is claimed.


## 2026-12-03 — evidence-only governance, Intel 2A–2D byte pinning, and R2.7.8 qualification

- The personal owner-approval dependency has been removed from the engineering critical path by R3. `OWNER_ACCEPTED` is optional governance metadata only if a real event is independently supplied. No such event is claimed or synthesized. Technical state is determined only by reproducible evidence.
- R3 has classified all 86 architecture/contract requirements: 68 contract-enforced/test-mapped, 14 partial, 2 deferred, one later-closed row (R25-009), and one optional-governance row (R24-008). E.3.6.2 remains NOT FULLY TECHNICALLY QUALIFIED because mandatory partial/deferred gaps remain.
- E.3.6.3-A1 acquired exact Intel SDM Volumes 2A–2D revision 093 bytes on Windows. Workflow run 47001957067 passed 14/14 PowerShell 5.1 tests; raw byte identities were computed once via System.Net.HttpClient and independently re-fetched/recomputed via System.Net.HttpWebRequest. Four of four byte lengths and SHA-256 values matched. Raw PDFs were held in memory only and were not persisted/uploaded.
- Intel byte identities are recorded in `Docs/H4.0-E.3.6.2-R3-Official-Source-Pin-Discovery-Register.json`: 2A 3,404,694 bytes / `87c5acb6f27e24d9d364841a0d2346c91a8482e36f403409954e2d2a8c817bac`; 2B 6,915,682 / `a261998ace8e07f624bf3e2486bb6cfe950fb8be8d0dc9631bcecb4c5ec953e4`; 2C 3,298,721 / `86651d693340a6fedb9851e459945eafbab83a877d4bbe2e4575fcfdb531bb68`; 2D 1,814,965 / `17b632da847e4757448e8afc950487b5d489da6c238de4551dc8cf6f799d3dcd`.
- E.3.6.3-A remains PARTIAL: Intel Volume 1 and Volumes 3A–3D plus change/errata bytes remain unpinned; Intel change-notice filename/cover mismatch (085 vs 084) remains unresolved. AMD APM volume revisions/bytes remain incomplete and use-terms review is still required before AMD-derived corpus work. No vectors are derived; corpus is NOT FROZEN.
- R2.7.8 exact-head PASS: commit `68471f0e74ba8a389c37f6f1c759ce00ae722148`, tree `0182e58ebf17be311b48a38e0a7e0241a33118df`; push run 47002589324/job 143898966478 and same-head PR run 47002596647/job 143898992466 both SUCCESS. R2.6 170/170; combined R2.7.1–R2.7.8 129/129; encoding 5/5; 74 repository files UTF-8/no-BOM; Stage 7A 23/23; 89 source/evidence bindings. Artifact 15670771807; ZIP SHA-256 `01f158f9785cd5325990058a0d97fc8289c6cc45467c722e75a5d7ea1dd2eb2b`; embedded JSON SHA-256 `1f4fd4954b61bdce148183e989285a509b15f00a3c737573a922a7ca37a64a12`.
- R2.7.8 added source acquisition/provenance tests and expanded exact-head evidence binding to include all six source-pin workflow/module/test inputs. It also reconciled two changed Git blob pins in the R2.7.2 and R2.7.3 registries while preserving superseded IDs. Historical failed run 47002391108 remains retained; corrective exact-head run passed 129/129.
- Next: E.3.6.3-A2 remaining Intel manuals/change notices/errata; E.3.6.3-A3 AMD APM per-volume identity and source-use terms. Then E.3.6.3-B schema/scope, C vectors, D evidence-qualified corpus release. In parallel, E.3.6.4-ABI must prove Sharnou-owned 64-bit pointer/length ABI. Decoder A/B and DPRB hardware proof remain blocked.
- No native Decoder A/B, no native 64-bit pointer ABI pass, no physical memory-read execution, no corpus freeze, no PE verifier promotion, no RE-5, no compiler promotion, no default-branch update, and no PR merge is claimed.


## 2026-12-03 — E.3.6.3-A2 Intel SDM source-set closure

- A2 initially failed twice on real defects preserved as historical runs: first the verifier hard-coded an obsolete four-volume list; the next correction contained a stray closing block/duplicate throw. The final verifier compares the exact 11-document ID set independent of sort order and has Windows PowerShell 5.1 parser regressions.
- Final A2 source workflow run 47058020890/job 144086196663: SUCCESS; source-manifest/PowerShell parser tests 21/21 PASS; 11/11 exact official Intel PDFs acquired; independent second retrieval 11/11 byte lengths and SHA-256 matched.
- A2 source artifact 15694994800, ZIP SHA-256 `3a5a98f7d977817efa468f3ed95841a2cbba6ef4da1ddff646810e0af9fe9297`; manifest JSON SHA-256 `68c9f7a7b623821436938e3b687816fd7a1e81caaf99b729fbbca271c46b3d24`; independent JSON SHA-256 `806568b65aba93332ab1575b455b1a4ec45774a2e89d94efdcca815125499c09`. No raw PDFs were persisted or uploaded.
- The official Documentation Changes PDF identity discrepancy is CLOSED from source evidence, not inference: cover PDF page 1 says Document Number 252046-085, September 2026; its revision history on printed page 7 lists -084/June 2026 and -085/September 2026. The prior observation that this PDF's cover number was 084 is superseded as incorrect.
- All Intel SDM volumes 1, 2A–2D, 3A–3D, 4 and the Documentation Changes 252046-085 document are now byte-pinned and independently re-fetched. Exact byte lengths/SHA-256 values and A2 workflow evidence are recorded in the R3 source register.
- A2 exact-head Stage 7A push run 47058020872/job 144086197318: SUCCESS. R2.6 170/170; R2.7.1–R2.7.8 129/129; source encoding 5/5; repository 75 UTF-8/no-BOM; Stage 7A 23/23; 90 tracked source/evidence inputs. Artifact 15695503800, ZIP SHA-256 `ecdd87b221275287acfd22b71359c27f1d627f37ccb827a831a07853361ea504`; embedded JSON 29,398 bytes, SHA-256 `5a74693838eb1e1088bd32e1f70ef52dd91ca7dd20ef59e4e34bdca85b635250`.
- Remaining: Intel family/model Specification Updates and applicability profiles (current characterized errata), AMD APM volume identities/terms, source-page-to-vector mapping, schema, vectors, corpus. No vectors are derived and corpus is NOT FROZEN.
- Next: E.3.6.3-A3 Intel Specification-Update applicability inventory; E.3.6.3-A4 AMD APM per-volume pin and source-use disposition; then B schema/scope, C specification-derived vector corpus, D immutable evidence-qualified corpus. E.3.6.4-ABI continues in parallel. Decoder A/B and hardware physical-read proof remain blocked.
- No OWNER_ACCEPTED event, owner approval, PE verifier promotion, RE-5 or default-branch promotion is claimed. PR merge remains unauthorized.


## A2 source-evidence supersession — 2026-12-03

The final Intel A2 source-pin run is 47058584672/job 144088066442 on head `88c538f78597a5c9f42a58bf596952c9664cd822`, success, with 21/21 PowerShell 5.1 tests. It supersedes the earlier successful source acquisition run 47058020890 for current evidence references while retaining that earlier run as historical evidence. Final artifact 15695639245, ZIP SHA-256 `b479209c99cf61b30c231a6bab0ba5a829a2dfc449696c60f8c044f8ffe60477`, manifest SHA-256 `b67824995c89a8e3bb48fd8d5f7dea3b021c77fdb1ff545e5cdea3ceacf09b2c`, independent-verification SHA-256 `26f07b78df52f4dc12a0209ceb4f58e0009e4aeab575759c15e6f60b8e4a626d`. All 11 Intel PDF byte identities still match independent re-fetch.


## 2026-12-03 — E.3.6.3-A3.0 applicability contract exact-head PASS

- Generated `Docs/H4.0-E.3.6.3-A3-Intel-Specification-Update-Applicability-Contract.md` and `...Applicability-Register.json`. A3.0 defines a vendor/mode/architectural-feature decoder profile and keeps product SKU/stepping errata as a separate optional layer; product execution errata are not universal decode oracles.
- Three current official Intel Specification Update candidates are discovery-only: 12th Generation Core 682436 Rev041 (October 2026), Core Ultra Processor 792254 Rev026 (November 2026), and Core Ultra Processors Series 2 834774 Rev025 (November 2026). All source bytes/hashes remain null; no raw Spec Update PDFs have been downloaded or claimed byte-pinned.
- A3.0 exact-head Windows qualification: head `345b9e0ae57281c311aa40299150b5364489bd34`, tree `657f115c577d3a50d0c8c7faf9848ad562149fbb`; Stage 7A push run 47060322077/job 144093905050 SUCCESS. R2.6 170/170; R2.7 combined 132/132; encoding 5/5; repository 77/77 UTF-8/no-BOM; Stage 7A 23/23; 92 evidence-bound paths. Artifact 15697536524; ZIP SHA-256 `4860e6c850544e73ced1218950e14f971c0612c2f69d2e65bee480523ed50dff`; embedded JSON 30,036 bytes, SHA-256 `8d25be3ecc5de225928e95584ab71fe8a6dbf54fddd22f3a534061791cf02d21`.
- Static A3 tests enforce no invented product CPU profile, no mislabeled metadata-only source as pinned, and a fail-closed classification for unresolved potential decoder impact. The failed predecessor run 47060186605 (one field-name mismatch) is preserved; corrected exact head passed.
- Next: E.3.6.3-A3.1 pin the three seed Spec Update PDFs (plus expand catalog to all applicable families derived from declared ISA scope); A3.2 item-level errata/clarification classification; A3.3 CPUID/feature mapping. Then A4 AMD five-volume/source-terms adjudication, B closed vector schema, C spec-derived vectors, D immutable evidence-qualified corpus. E.3.6.4-ABI remains parallel.
- A3.0 is not A3 complete: 0 Spec Update byte hashes, 0 item adjudications, 0 derived vectors, no corpus freeze. No product SKU support or errata behavior is claimed.


## 2026-12-03 — E.3.6.3-A3.1 Intel Specification Update seed byte pins

- A3.1 acquired three initial Intel product Specification Update PDFs and independently re-fetched each using a distinct .NET transport. Exact identities:
  - 682436 Rev041: 1,394,316 bytes, SHA-256 `fd9a1a7765d25aef72bf5883b9524f8652e4af5d088b033a01b4d0fd598a02a7`.
  - 792254 Rev026: 1,276,680 bytes, SHA-256 `281466c1d6a65aff00937e5ed1e9034ed13705bd5020d50ee8dabe92c9c94f6a`.
  - 834774 Rev025: 1,373,186 bytes, SHA-256 `1dda00ee76a3f8ac87e6127e31ec935c2ea90e9200f53b95d30599c3049758d7`.
- A3.1 source workflow run 47061212933/job 144096897121 SUCCESS; Windows PowerShell 5.1 22/22 tests; fourteen-document combined manifest acquired and independently re-fetched 14/14. Artifact 15696673899, ZIP SHA-256 `9e013f772f71bce6ceb7db7f1bfa072f32eac0b20c8e6a398ea444aad6307be3`; manifest SHA-256 `799ae80dd060ec3bb24ca7a0ce3fd0a915a57d73c1439ee0594a0a28c3af3936`; verification SHA-256 `85c4f5800327c3f2e7308984a6b20ae5367cd497687da22faef5e8c3fb77e6d8`. Raw PDFs memory-only; metadata manifests only.
- Stage7A code qualification on source-tool head `6b650951e5e295552e186ff030fc78200fe6f213`, tree `38a34911b2d15b38417a2b6c57359b7bd673ef07`: run 47061212959/job 144096896515 PASS; R2.6 170/170, R2.7 132/132, encoding 5/5, 77 UTF-8/no-BOM files, Stage7A 23/23, 92 source bindings. Artifact 15695998963, ZIP SHA-256 `3480592cf2673037d1a24b9435ef62983697f7b477fc5e28b4539a878d224e14`; embedded JSON SHA-256 `bb2b646cf3fe7277dbff3927d3d10a578c83dd819ca36e6cd97e115f2acd903c`.
- This pins only the three initial seeds; catalog completeness is not established. CPUID/stepping transcription and independent review remain pending. No errata item is adjudicated; no SKU selected; zero vectors; corpus not frozen.
- Next: A3.2 CPUID/stepping transcription + independent review; A3.3 item-level decoder-impact classification; A3.4 catalog completeness. Then A4 AMD per-volume byte/source-terms gate, B schema, C vectors, D immutable corpus. E.3.6.4-ABI remains parallel.


## 2026-12-03 — A3.1 source pin and exact-head evidence binding recorded

- Three seed Intel Product Specification Update PDFs were byte-pinned and independently re-fetched with matching lengths/SHA-256: 682436 Rev041 (1,394,316 bytes, `fd9a1a7765d25aef72bf5883b9524f8652e4af5d088b033a01b4d0fd598a02a7`); 792254 Rev026 (1,276,680 bytes, `281466c1d6a65aff00937e5ed1e9034ed13705bd5020d50ee8dabe92c9c94f6a`); 834774 Rev025 (1,373,186 bytes, `1dda00ee76a3f8ac87e6127e31ec935c2ea90e9200f53b95d30599c3049758d7`).
- A3.1 source run 47061212933/job 144096897121: PASS; tests 22/22; 14/14 combined source-document independent re-fetches. Metadata artifact 15696673899; ZIP SHA-256 `9e013f772f71bce6ceb7db7f1bfa072f32eac0b20c8e6a398ea444aad6307be3`; manifest SHA-256 `799ae80dd060ec3bb24ca7a0ce3fd0a915a57d73c1439ee0594a0a28c3af3936`; verification SHA-256 `85c4f5800327c3f2e7308984a6b20ae5367cd497687da22faef5e8c3fb77e6d8`. Raw PDFs memory-only; metadata manifests only.
- Final docs/test exact head `316ecdec33e296d4a302fb5557d8658c96477f5d`, tree `680e8d021b06c73aafb0e49367bca01247b88057`: Stage 7A run 47062466293/job 144101108785 SUCCESS; R2.6 170/170, R2.7 133/133, encoding 5/5, 78 UTF-8/no-BOM, Stage 7A 23/23, source binding 92. Artifact 15696624521; ZIP SHA-256 `9f1eb216b5a169599ea781864de90cad793dfc2f086f9a9a2fd71440bc25405c`; embedded JSON SHA-256 `e510d52eb7c8dcf0945009b6d56131eaf5f803bf6c74071643c6106d15c48199`.
- A3.1 closes only the initial three-document seed byte acquisition. CPUID/stepping transcriptions and product update item-impact classifications remain pending independent review; catalog completeness is not established; no SKU selected, no vectors generated, corpus not frozen.
- Next: A3.2 transcription/review, A3.3 item-level impact classification, A3.4 catalog coverage; A4 AMD per-volume/source-terms gate, B schema, C vectors, D immutable corpus. E.3.6.4-ABI remains parallel.


## 2026-12-03 — E.3.6.3-A3.2 qualified: 17 CPUID/stepping rows

- A3.2 transcribed 17 product-line rows from the three A3.1 byte-pinned Intel Specification Updates: seven from 682436 Rev041, three from 792254 Rev026, and seven from 834774 Rev025. Each row records its exact source PDF SHA-256, byte length, printed page, source table cells, product line, stepping label, and CPUID signature.
- Primary CPUID signature decoder uses fixed-width mask-and-shift extraction. The independent test uses binary-string slicing and recomputes all eight raw fields plus normalized family/model. **17/17 rows matched**.
- Final exact-head Stage7A: commit `a6916aab5b6192e81ccf9b8ff58942446bfe3e91`, tree `608cf05755b5fbbd6099c63d3c02f68a4bd105a1`, run **47065371673** / job **144110887670**, SUCCESS. R2.6 170/170; R2.7.1–R2.7.8 137/137; encoding 5/5; repository 80 UTF-8/no-BOM; Stage7A 23/23; 96 evidence-bound inputs.
- Evidence artifact **15698684974**; ZIP SHA-256 `ed5bb08593db3af986b4a65af67e135b8d7c86b3874bdb2d1f09df3516e63314`; embedded JSON **31,249 bytes**, SHA-256 `305d2567be6e8c466e74c03ecbc0ac998ac9a85ccf286cd1abbe7bdebac0f0e2`.
- No product SKU/stepping is selected as a Sharnou target profile. No erratum item is adjudicated, no vectors are derived, and corpus is not frozen. No second human review or owner approval is claimed.
- Next: **E.3.6.3-A3.3 — Item-Level Intel Errata/Clarification/Decode-Impact Adjudication**, followed by A3.4 catalog coverage, A4 AMD APM per-volume/source-use disposition, B vector schema, C specification-derived vectors, D immutable evidence-qualified corpus. E.3.6.4-ABI remains parallel.


## 2026-12-03 — E.3.6.3-A3.3 targeted Intel errata adjudication

- The evidence-only technical gate remains controlling. No owner approval, signature or personal attestation is required or claimed. A3.2 did not receive a second human review; this is not represented as completed.
- The authoritative A3 sequence is now A3.0 applicability contract → A3.1 seed byte pinning → A3.2 CPUID/stepping transcription → A3.3 targeted item-level Intel errata/decode-impact adjudication → A3.4 full Intel Specification Update catalog reconciliation → A4 AMD APM source/terms disposition → B vector schema → C source-derived vectors → D immutable evidence-qualified corpus. E.3.6.4-ABI runs in parallel.
- A3.2 remains PASS for 17 product-line CPUID rows. Mask/shift and a dissimilar bit-string-slicing implementation matched 17/17. Exact-head Windows qualification: head `a6916aab5b6192e81ccf9b8ff58942446bfe3e91`, run 47065371673/job 144110887670; R2.6 170/170; R2.7 137/137; Stage7A 23/23; 96 evidence-bound inputs. Second human reviewer NOT CLAIMED.
- A3.3 adjudicates 16 targeted items from the exact-pinned Intel sources 682436-041, 792254-026 and 834774-025: 11 PRODUCT_EXECUTION_ERRATUM, 5 NO_DECODER_IMPACT, zero unresolved within this candidate set. No direct decode-rule or normative feature-bit change was identified in this candidate subset.
- Key rule: ADL004/MTL084/ARL079 missing-#UD behavior does not negate CPUID feature gating; absence of #UD is not evidence the feature is enabled. ADL015/017/018/039 do not change the 15-byte architectural maximum or caller-span physical-read contract. DTLB-way and PMU event anomalies remain outside the decoder oracle.
- New ledger: `Docs/H4.0-E.3.6.3-A3.3-Intel-Errata-Impact-Ledger.json`; report: `Docs/H4.0-E.3.6.3-A3.3-Intel-Errata-Impact-Adjudication.md`. Each targeted item binds source SHA-256, byte length, printed detail page, summary table/status slots, classification, rationale and feature/decoder effect.
- A3.3 is bounded to the 16 selected candidates, not full document/catalog closure. A3.4 remains pending to enumerate applicable Intel update families and disposition all remaining mandatory items. No product SKU selected, no decoder vector derived, corpus NOT FROZEN.
- AMD APM individual volume identities/source-use terms remain unresolved. Native 64-bit pointer/length ABI, Decoder A/B and DPRB hardware physical-read proof remain unqualified. No PR merge, PE-verifier promotion, RE-5 or default-branch update.


## A3.3 final exact-head Windows qualification — 2026-12-03

- Exact qualified head `d4264d033bbe28faffb1901a0309e3b2b0170f5e`, tree `984a55d3d091cf4b7c2523f01c6b1f833d427953`.
- Stage 7A push run **47069429403** / job **144124729807**: SUCCESS. R2.6 170/170; R2.7.1–R2.7.8 144/144; encoding 5/5; repository 81/81 UTF-8/no-BOM; Stage 7A 23/23; 98 exact-head evidence bindings.
- Artifact **15701211357**: ZIP 9,836 bytes / SHA-256 `5a80dd484e48f54678d91197560832e4d2f0660314b7f46f32fa0758a451ae7f`; embedded JSON 31,850 bytes / SHA-256 `c1e7b506ef33d8d48d377deae8b8a2f6cb295437991608ac96fe6df2ae5c756a`. Hashes independently recomputed; embedded HEAD/tree match.
- First A3.3 run 47069255394 remains historical FAILED evidence; two assertions were repaired on the final head.
- No same-head pull_request event confirmation is claimed. PR #128 remains OPEN / DRAFT / UNMERGED.
- A3.3 adjudicates 16 targeted candidates only. A3.4 full Intel catalog/item reconciliation remains pending; corpus is NOT FROZEN.


## Final A3.3 documentation-bearing exact-head qualification — 2026-12-03

- Final head `04c89f810a5eb2097c97bdfd8b4d51f91b263bf5`, tree `163ccef4d8ba064d665872799bd488f5705b9c9c`.
- Stage 7A Windows push run **47070123904** (run 1082), job **144127096382**: SUCCESS.
- R2.6 170/170; combined R2.7.1–R2.7.8 144/144; encoding 5/5; repository UTF-8/no-BOM 81/81; Stage 7A 23/23; exact-head evidence binding 98 source/evidence inputs.
- Artifact **15701361914**, ZIP **9,833 bytes**, SHA-256 `98a069e348d14044cd0b0d5286ed032702b55f02bff576294133bb8cd4b8f805`; embedded JSON **31,850 bytes**, SHA-256 `6e7fedb188592b218b3ffdab0c211abd30a19e67e982984ee1ddc64ca57a7194`. Both digests independently recomputed; embedded status/head/tree match.
- This is a push-run qualification only; no separate same-head pull_request event result is claimed. PR #128 remains open/draft/unmerged.
- The first A3.3 test attempt (47069255394) remains recorded as failed historical evidence; final exact-head R2.7 suite passed 144/144 after correcting its two assertions.
- A3.3 is still a targeted 16-item candidate adjudication, not complete catalog review. A3.4 remains next. No owner approval is required or claimed; no product SKU selected; no vector created; corpus NOT FROZEN.


## 2026-12-03 — E.3.6.3-A3.4.0 Intel candidate census exact-head qualification

- Evidence-only governance remains controlling: no owner approval/signature/personal declaration required or claimed; no OWNER_ACCEPTED event synthesized.
- A3.4.0 parsed the pinned Intel-maintained microcode release-note snapshot at commit `d71fe4e2f0f70a49ebbac7f2c7e915f181361974`, blob `7b6882a7c0abb5540863657d80704cdeb680edd6`, 157,503 bytes. Snapshot covers 43 release sections (20261110 through 20190312).
- Deterministic census: 35 unique numeric `getContent/<id>` linked document candidates; 3 initial seed documents already byte-pinned (682436/041, 792254/026, 834774/025); 32 remaining linked candidates unpinned; 11 legacy Intel product-update URLs without the standard numeric link form; one unlinked title-only Core Series 2 P-core candidate.
- Scope boundary: this is a secondary source census from Intel microcode release notes, not the exhaustive Intel EDC Datasheets and Specification Updates catalog. No document revisions or current bytes are implied for the 32 discovery-only candidates. Legacy links and the one unlinked reference are not excluded. No SKU is selected.
- A3.4.0 exact code-head qualification: commit `ca1bdfc9650a9c5e052253074e022a4bfb06f7c7`, tree `e7d425f97a69324e1481bfeaccaf6764a1d5dffa`; Stage 7A Windows push run 47076622858/job 144149440717 SUCCESS. R2.6 170/170; R2.7.1–R2.7.9 151/151; source encoding 5/5; repo 83/83 UTF-8/no-BOM; Stage 7A 23/23; exact-head binding 101 files.
- Artifact 15704710855, ZIP SHA-256 `e021f9fa5a6c3d7548f1fff89f867a7f94726c1686d3538114f10ea85c4b741f`; embedded JSON 32,757 bytes, SHA-256 `19f353724d9e105060af5f78713a3e7c431c67e097cfe7eb6df24f277ecfa5c5`. ZIP/JSON hashes independently recomputed; embedded PASS/HEAD/tree match.
- Two failed attempts are preserved: 47075965076 identified an outdated A3.3 register status assertion; the first corrected attempt 47076175541 then exposed a stale evidence-writer JSON key. The final writer/schema regression fix passed 151/151 and now emits `R2.7.1_through_R2.7.9`.
- Next: A3.4.1 byte-pin all 32 remaining official linked numeric IDs via two separate retrieval transports; fail closed per inaccessible or wrong-content response. A3.4.2 reconcile 11 legacy URLs and the Core Series 2 P-core candidate. A3.4.3 compare the candidate universe against the authoritative Intel EDC collection. A3.4.4 inventory every erratum/change/clarification. A3.4.5 reconcile all 16 existing A3.3 items against current docs and adjudicate all in-scope items. A3.4.6 evidence-qualified Intel A3 closure.
- Parallel: A4 AMD per-volume source identities and source-use terms (or explicit AMD scope deferral); E.3.6.4-ABI actual Sharnou native 64-bit pointer/length proof. B/C/D schema, derived vectors and corpus stay gated.
- No vectors, frozen corpus, native Decoder A/B, native ABI pass, hardware physical-read proof, PE-verifier promotion or RE-5 execution is claimed.


## 2026-12-03 — E.3.6.3-A3.4.1 per-document Intel source evidence capture

- The ownerless technical gate remains controlling. No owner approval, signature, identity disclosure or `OWNER_ACCEPTED` event is claimed or synthesized.
- A3.4.1's all-or-nothing source fetch defect was repaired. The Windows source workflow now emits one manifest row for all 46 expected documents, stores exact byte identities only for successfully validated PDFs, preserves inaccessible rows as BLOCKED with null size/hash and HTTP attempts, and continues after 403/wrong-content/invalid-PDF outcomes.
- Exact source workflow run **47084755208** / job **144177705281** SUCCESS; PowerShell 5.1 regressions **34/34 PASS**; acquisition and independent re-fetch steps both succeeded.
- Result: **26/46** source PDFs byte-pinned and independently re-fetched through HttpWebRequest with identical byte lengths/SHA-256; **20/46** remain BLOCKED_HTTP_403. The 35-document numeric Product Specification Update census has 15/35 byte-pinned (3 original A3.1 seeds + 12 newly pinned) and 20/35 blocked.
- Source artifact 15708032049: ZIP 12,549 bytes / SHA-256 `a9617b9e450630c0a56d67bd45dc118192df51171913e1be89bae643bbb1ed9c`; manifest 131,192 bytes / SHA-256 `468d74423760f03cf0875a2dfa99f276d7e87a9e7635541d9b71f17c7b38a697`; independent verification 45,881 bytes / SHA-256 `c278e0bc64b4a75fff057c741069b7b1456a32270b6906fe5622194f83fa4784`. Raw PDFs were held in memory only and not persisted/uploaded.
- 12 additional candidate byte identities are recorded in the R3 source register; revision/date remains NOT_YET_READ_FROM_PDF pending cover/revision-history inspection.
- ID 631123 is marked Intel Confidential by the EDC result. Do not bypass the access restriction; keep it blocked. The HTTP 403 on the other 19 records is an observation, not a conclusion that they are confidential.
- Exact-head Stage 7A push qualification on code head `3e0ce43bad91b22b0cc77933eb43458216879e6b`: run **47084754907** / job **144177703026** SUCCESS; R2.6 170/170; R2.7.1–R2.7.9 151/151; encoding 5/5; repository 83/83 UTF-8/no-BOM; Stage 7A 23/23; 101 evidence bindings. Artifact 15707757804, ZIP SHA-256 `0379d0cfa2b6b61c04d5b5137a497fc094115c8d9b69ffacf07d3a9736ada43f`; embedded JSON SHA-256 `a177c7ce2f55443c44e728fde57498dd7359ef79c1aefcd7ab16deb221d3e74a`. No same-head pull_request event qualification is claimed.
- Historical failed runs 47084242691, 47084384082 and 47084521155 are preserved; final run 47084755208 passed.
- Next: A3.4.1-B cover/revision audit for 12 newly pinned docs; A3.4.1-C resolve official EDC routes or document blockers for 20 blocked; A3.4.2 legacy URL/title-only mapping; A3.4.3 complete EDC catalog reconciliation; A3.4.4 per-document item inventory; A3.4.5 complete item-level decoder-impact adjudication; A3.4.6 Intel source closure. A4 AMD source/use-terms disposition and E.3.6.4-ABI remain parallel.
- No source vector, SKU selection, frozen corpus, native Decoder A/B, native pointer ABI, or physical read proof is claimed.


## Final A3.4.1 report-bearing revision qualification — 2026-12-03

- The report/register/AI-record revision at HEAD `928812c0f295252b761d139be7ba16a194071d64`, tree `c3d941a6141d46133a7fc33456862d3d7a3cd8fc`, passed exact-head Windows Stage 7A push run **47086337893** / job **144183296595**.
- Results: R2.6 170/170; R2.7.1–R2.7.9 153/153; source encoding 5/5; repository 84/84 UTF-8/no-BOM; Stage 7A 23/23; exact-head evidence binding 102 files.
- Artifact 15709681055; ZIP 10,210 bytes, SHA-256 `ebc38ebcdb8b164fc7aaa129848be9d036de96cc913f059fb12240003801dff2`; embedded JSON 33,097 bytes, SHA-256 `506ab4362d8a19531c03f93f6afea2cecc6db09d0b5bd907c773d14ab0ada2ad`. Both hashes were recomputed locally; embedded HEAD/tree/status match.
- This is a push-run qualification only. No same-head PR event qualification is claimed.
- Source set remains PARTIAL: 26/46 pinned, 20/46 blocked; no vectors/corpus. Current next steps remain A3.4.1-B/C, A3.4.2, A3.4.3, A3.4.4, A3.4.5, A3.4.6; A4 AMD terms and E.3.6.4-ABI in parallel.


## 2026-12-03 — Evidence-only governance and A3.4.1-D implementation

- Starting branch: `audit/h4-e36-2-decoder-contract`; starting HEAD: `d9e63fee5750f4cc25394a831423c03c0e634eb1`.
- Mandatory preflight completed: `AI_START_HERE.md`, this state file, development plan, issue register, README, PR #128, current branch and relevant route/qualification workflows inspected.
- R3 has removed owner attestation from the technical qualification critical path. No owner acceptance is inferred or emitted. Historical plan text that required owner acceptance is superseded by the R3 evidence-only adjudication.
- A3.4.1-C push run `47105806491`, job `144251174435`, completed successfully. Its logs show route resolver tests 23/23 and a metadata-only artifact (ID `15720895110`, 4,471 bytes, SHA-256 `bbbc503b33c26d0eb8191887b588e7847a5d9ecf25e2315b5703c6841b93c85e`). Workflow log summary: 9 public HTML pages; 4 independent PDF byte matches; 5 pages without an exposed direct PDF endpoint; 1 direct-PDF route not byte-pinned. Nine further IDs have no confirmed public EDC page route; document 631123 remains an access-unattempted Intel Confidential block.
- Added the A3.4.1-D artifact downloader, evidence reconciler, report writer, 24-case mutation suite and Windows workflow. The workflow verifies the pinned artifact ZIP and reconciles its route rows against the canonical pre-integration source register without modifying that register. Four matched PDF records remain provisional until cover/revision and errata adjudication.
- Exact-head A3.4.1-D Windows qualification is PENDING until its new workflow runs. No test pass is claimed for the added code yet.
- Existing qualification remains bounded: R2.7.7 PASS on its exact historical head only. Stage 7A on the starting head is PASS only for that head. No decoder, corpus, ABI, physical-read, RE-5, PE-verifier promotion or merge is claimed.
- PR #128 remains OPEN / DRAFT / UNMERGED. No new PR, merge, default-branch update or manual workflow dispatch is performed.
- Next: inspect the exact-head A3.4.1-D and Stage 7A workflow results; repair any failures; only then update the route evidence ledger if the actual artifact reconciliation proves each record. Keep the Intel source set PARTIAL and AMD source scope deferred.


## 2026-12-03 — A3.4.1-D exact-head qualification and defect repair

- Starting branch HEAD: `d9e63fee5750f4cc25394a831423c03c0e634eb1`; resulting implementation/qualification head: `5f6c5612d0b097d7ee775ef0558413870cbe2597`.
- A3.4.1-D added the fail-closed route artifact downloader, reconciliation module, overlay writer, 24-case mutation/regression suite and Windows workflow.
- Three distinct defects were found and repaired from actual CI evidence: strict-mode access to an absent route property; a mutation test assigning a property that the object did not contain; and the downloader's missing `System.Net.Http` assembly/User-Agent prerequisites. Failed runs remain preserved as historical evidence.
- Final D workflow: run `47113954401`, job `144279790103`, SUCCESS. Route tests: **24/24**. Artifact 15720895110 downloaded and independently verified at exactly 4,471 bytes and SHA-256 `bbbc503b33c26d0eb8191887b588e7847a5d9ecf25e2315b5703c6841b93c85e`. Reconciliation output: 9 public pages; 4 byte identity matches; 5 pages with no PDF endpoint; one unpinned historical direct-PDF route; nine no-public-route candidates; one confidential hard block. Result remains Intel source-set PARTIAL and canonical source register unchanged.
- D output artifact: `15722398361`, 1,752 bytes, SHA-256 `4e866b49bb38a75b4ce53e006c06bc6331aa5eda0e7bf6122455931400bff1d3`.
- Same-head Stage 7A workflow: run `47113954515`, job `144279789645`, SUCCESS. R2.6 **170**, R2.7.1–R2.7.10 **158**, Stage 7A **23/23**, evidence binding **109 tracked inputs**.
- D only reconciles route evidence; the four PDF identities are provisional until cover/revision and errata applicability work. No canonical source pin count is promoted, no vectors/corpus are released, and no AMD source-use issue, native ABI, Decoder A/B, physical-read proof, RE-5, PE promotion or merge is claimed.
- PR #128 remains OPEN / DRAFT / UNMERGED. Evidence-only governance remains controlling; no owner acceptance event has been fabricated.


## 2026-12-03 — A3.4.2-B implementation and qualification boundary

- A3.4.2-B adds a closed Intel HTTPS host allowlist, manual per-hop redirect validation, a 20 MiB in-memory limit, System.Net.HttpClient plus System.Net.HttpWebRequest retrieval, strict PDF response checks, exact SHA-256/length matching, and a metadata-only output format. It does not persist or upload PDF bytes and does not mutate the canonical source register.
- Added a separate corpus-eligibility gate requiring a byte pin, source-use permission, current revision, errata adjudication, and confirmed processor applicability. A byte pin by itself cannot make a document corpus-eligible.
- Added exact-run evidence binding in the acquisition manifest plus adversarial checks for wrong run/head, duplicates, unapproved redirects, fabricated hashes, status/count mismatches, source-use promotion, and raw PDF retention.
- Initial acquisition workflow attempts exposed an artifact upload path issue caused by a malformed absolute Windows path; the output was moved into a workspace-relative evidence directory. An additional test correction fixed the pinned expected HEAD in the redirect-mutation case.
- **Final status:** A3.4.2-B remains IMPLEMENTED / EXACT-HEAD WINDOWS QUALIFICATION PENDING until the current branch-head workflow has passed the candidate tests, evidence-manifest tests, all five acquisition outcomes, post-acquisition contract validation, and metadata artifact upload. HTTP 403 or other access blockers must remain BLOCKED and must not be bypassed or converted into source pins.
- Current canonical Intel inventory remains 26/46 total documents and 15/35 numeric Specification Update candidates byte-pinned; do not promote the five new candidates unless their two-transport bytes independently match and later cover/revision and rights gates pass.
- Native corpus, ABI, Decoder A/B and physical-read qualification remain NOT QUALIFIED.


## 2026-12-03 — A3.4.2-B source-access result and A3.4.2-C identity correction

- Exact-head A3.4.2-B tooling run 47121751956 passed on source head `628ca48c1f2e2eff5c15579f11810b91ca6993e4`. Candidate/PDF guard suite: 34/34. The metadata-only evidence artifact is 15730456580 (1,899 bytes; GitHub ZIP SHA-256 `bc175e99e87d0813e188473e48c32a1ae6a91618dbd9b05d5afae814a69b11ed`).
- Independently inspected the artifact bytes. Each of the five candidates (714071, 334663, 730694, 332317, 338014) returned HTTP 403 through both HttpClient and HttpWebRequest. Result: 0/5 byte-pinned, 5/5 blocked. No PDF hash was invented; raw response/PDF bytes were not retained; canonical pin totals unchanged. This qualifies the acquisition tooling and its PARTIAL-result evidence, not the five PDFs.
- The first evidence-manifest mutation test was not independently visible in the run log because the workflow chained PowerShell scripts using native-process `$LASTEXITCODE` checks. The workflow is being corrected to run the two PowerShell suites as separate steps with explicit completion markers. Its synthetic one-pin test also needs valid application/pdf content-type fields; that fixture is corrected.
- A3.4.2-C corrects the 10th Gen duplicate-ID interpretation: 341079 is the publication document number; 615213 is preserved as a historical Intel delivery/content ID alias for the same publication. Intel's current EDC page displays public version 023 dated 2026-04-01. The 615213 official content page links a historical getContent file with 615213 in the storage filename; independent bibliographic evidence maps that route to document 341079-013. This closes the false duplicate publication count but does not claim a byte hash or observed redirect from the separate marketing URL.
- Corrected crosswalk accounting: 11 publication IDs; 2 existing canonical pins; 9 need new byte/revision evidence; 0 ambiguous multi-publication references; one unrelated provisional Xeon E5 identity remains; Core Series 2 P-core reference remains unlinked.
- Same-head Stage 7A run 47121751891 passed R2.6 170, R2.7.1–R2.7.10 158, Stage 7A 23/23, and evidence binding for 113 tracked files.
- PR #128 remains OPEN / DRAFT / UNMERGED. No new source pins, corpus vectors, corpus freeze, native ABI/decoder or physical-read qualification are claimed.


## 2026-12-03 — A3.4.2-C and A3.4.2-B exact evidence

- A3.4.2-C run `47129388790` on `71cd0813796e030e08f6c7bdfca800d4a1782ced`: **32/32 PASS**. The 10th Gen duplicate publication interpretation is corrected: doc 341079 is the current publication identity, version 023 (2026-04-01), while 615213 is preserved as a legacy content-delivery identifier. This did not pin either PDF or observe the legacy product marketing URL redirect.
- A3.4.2-B run `47129470794` on `1ca2eef7f984411daa691c2483e63a9c3eb9a46b`: candidate/PDF guard tests **34/34 PASS**, evidence-manifest adversarial tests **18/18 PASS**, acquisition evidence contract PASS, metadata-only artifact upload PASS. The five candidates 714071, 334663, 730694, 332317 and 338014 returned HTTP 403 through both transports: **0/5 pinned, 5/5 blocked**. This is a qualified acquisition pipeline with a PARTIAL source outcome, not successful source-byte coverage.
- Artifact 15735001889: 1,896-byte ZIP; SHA-256 `270a0ebe9d3361c5e76735cb89a6b9ad74bde72f886ede27f23d0c33ae456a7a`. Independently downloaded and inspected. The sole JSON entry has SHA-256 `ef4c58c699d84999bdfc807c7e80b4657241feebddfbdb5d5e381afbd06926eb`, binds head/run, has five rows, 0 byte pins and 5 explicit blocked rows. All rows report both HTTP 403 responses and retain no raw bytes or hash.
- Same-head Stage 7A run 47129470604: R2.6 **170**, R2.7.1–R2.7.10 **158**, Stage 7A **23/23**, exact-head evidence binding **114 tracked files**. Evidence-binding artifact 15733843013 (11,375 bytes; SHA-256 `d80db78e06a46dbfd8abf6311ba08e2550d2bd9e32267694d8d1227a61e3a0c4`).
- A3.4.2-C is qualified on its exact crosswalk/test commit; B and Stage 7A are qualified on the later exact head. No canonical source pin total changed. PR #128 remains OPEN / DRAFT / UNMERGED.


## 2026-12-03 — A4 AMD exact-byte qualification

- A4 Windows run `47133167649` on exact head `142a8c4b20ec268ce50835022c5fe3ede9b9bd89`, job 144348107468: **SUCCESS**.
- Source/revision/PDF guards: **31/31**. Evidence-manifest mutation suite: **15/15**. Acquisition and exact-head/run evidence validation passed. Metadata artifact uploaded.
- AMD APM Volume 2 (publication 24593) Rev 3.46, released 2026-10-28: 15,813,681 bytes, SHA-256 `e4130d5aa26227b6a116d75af9e0f6e5adb4c034ff0d49a3c0fe73c3f49794cf`; HttpClient and HttpWebRequest both HTTP 200.
- AMD APM Volume 3 (publication 24594) Rev 3.39, released 2026-10-28: 16,226,519 bytes, SHA-256 `b598514b19f204d973040d9867a7ffc48c949009a8b3dc86b20c9188e721ee45`; both transports HTTP 200.
- Evidence artifact `15739715735`, 1,512-byte ZIP, SHA-256 `730c9623f5ff80ee9cfab72984b0b384ec30808a32cf13d0edfa66f60bedd3d1`; the 6,113-byte JSON entry SHA-256 `09ac9995a66e0576a82d53beb5928253c3626747ce548aabcb0f058610fdbe48`. The downloaded archive was independently inspected; it contains only metadata JSON, no PDF bytes.
- Exact-byte identity is proven for two volumes only. Source-use terms remain NOT_ADJUDICATED; no corpus permission is inferred. Vol1 3.25 and Vol4 3.27 are secondary-only candidates, and Vol5 3.16 is NDA-restricted. A4 remains PARTIAL.
- Same-head Stage 7A run `47133167397`: R2.6 170, R2.7.1–R2.7.10 158, Stage 7A 23/23, exact-head R2.7.10 evidence binding 116 files.
- Full Reverse Engineering remains not complete: Intel catalog/errata closure, AMD remaining sources/terms, frozen decoder corpus, native ABI, independent native decoders, PE decode integration, DPRB guard-page proof and final differential qualification remain open.


## 2026-12-03 — E.3.6.3 continuation and exact-head qualification

- Current branch head recorded for this snapshot: `0abe9f36105b360334613ce0add3ad1842582b72`; PR #128 remains OPEN / DRAFT / UNMERGED.
- A3.4.4 run `47156490622`, job `144431816824`, SUCCESS on that exact head; regression suite `60/60 PASS`. The 835486 Rev017US summary inventory retains 103 rows (102 active, GNR28 Removed). Fifteen item details are provisionally screened: GNR11, GNR20, GNR61, GNR62, GNR70, GNR71, GNR76, GNR77, GNR78, GNR83, GNR90, GNR96, GNR99, GNR102 and GNR103. The remaining 87 active details are not semantically adjudicated. Source PDF bytes and exact affected-stepping mapping remain unqualified; no vectors were generated.
- Same-head Stage 7A run `47156490639`, job `144431816846`, SUCCESS: R2.6 `170`; R2.7.1–R2.7.10 `158`; Stage 7A `23/23`; UTF-8 check `132 files`; evidence binding `120 tracked files`. Artifact `15751946168` (11,866 bytes; SHA-256 `8fcd03f32704dce8a32d25a037aeb3f274bb309d57c4f6719dc3d3490d674fd2`).
- E.3.6.3-B vector contract passed `35/35` on exact head `20d99f3a58e2fc0b0e03656f825ea8694b1f6b84` (run `47153802338`). E.3.6.3-C independent derivation/corpus-release gate passed `13/13` on exact head `09eb1974d8423155544c3ced5ad3fa83d2728775` (run `47154910788`). Both are verifier/tooling qualification only; zero normative vectors and zero corpus entries exist.
- A3.4.2-B run `47129470794` passed the dual-transport acquisition pipeline and its 34 candidate/PDF checks plus 18 adversarial evidence-manifest checks. All five official Intel PDF candidates (714071, 334663, 730694, 332317, 338014) returned HTTP 403 through both transports: `0/5 pinned, 5/5 blocked`. Metadata artifact `15735001889` (1,896 bytes; SHA-256 `270a0ebe9d3361c5e76735cb89a6b9ad74bde72f886ede27f23d0c33ae456a7a`). Do not bypass these access controls.
- A3.4.2-C binds the 615213 delivery alias to 341079 without inventing a second source pin; the old marketing redirect itself was not directly observed. A3.4.2-D exact workflow guards confirm Core Series 2 with P-cores remains DEFERRED, with no Specification Update document ID, PDF URL, revision or hash claimed. Explicitly exclude false mappings to 834774 and 615781.
- A3.4.3 passed its 45/45 catalog-metadata reconciliation tests (run `47138018298` on `b9a4a60a3f85731dee0720de62dcdcac710f1ef8`), but only 12 public EDC metadata records are available against 35 candidate IDs; 20 remain blocked and Intel itself does not expose a complete un-gated catalogue export in this evidence set. Global catalog status remains PARTIAL.
- A4 run `47133167649` pinned AMD APM Vol2 publication 24593 Rev3.46 and Vol3 publication 24594 Rev3.39 by two independent transports. Vol1 Rev3.25 and Vol4 Rev3.27 remain secondary-only claims; official pages remain at Rev3.24 and Rev3.26 respectively. Vol5 remains NDA-restricted. The two pinned volumes are not approved for corpus use; source-use permission is NOT_ADJUDICATED.
- ABI evidence remains scope-limited to the internal Windows x64 pointer/length convention. External C ABI, complete stack-argument/unwind interoperability, native Decoder A/B and physical-read guard-page/watchpoint qualification are still open. No end-to-end Reverse Engineering system completion is claimed.


## 2026-12-03 — Evidence-only scope gate and latest exact-head qualification

### A3.4.6-A — Source-use and normative-scope evidence gate

- Added the machine-readable source-use ledger, report, Windows PowerShell test and workflow under `Docs/H4.0-E.3.6.3-A3.4.6-A-*`, `Tools/E3_6_3_A3_4_6_A`, and `.github/workflows/source-use-normative-scope.yml`.
- A3.4.6-A passed **20/20** on commit `5c37b8235c9c6fd2920442de8b014782cb13fc02`, run `47166694924`, job `144468625874`.
- The gate reconciles all ten Intel SDM revision-093 document/hash/length identities against the canonical source register; checks Intel Documentation Changes 252046-085; checks the A4 metadata proof for AMD APM Volumes 2 and 3; preserves NDA-restricted Volume 5; and mutation-rejects corpus-freeze promotion, unsupported AMD permission promotion, fabricated owner approval, and removal of an Intel volume.
- Technical result: Intel SDM source identity ACCEPTED (identity only); Intel derived-corpus/use clearance DEFERRED; AMD Volumes 2/3 byte identity ACCEPTED (identity only); AMD-derived corpus and AMD processor profile DEFERRED; AMD Volumes 1/4 not independently pinned and Volume 5 NDA restricted. No legal conclusion is claimed.

### A3.4.4-D — Full summary-title relevance triage

- All 103 summary rows in Intel 835486-017US are represented in a machine-readable triage; 102 active and one Removed.
- Nineteen title candidates with potential instruction/feature/exception/virtualization relevance have public HTML detail screens. None establishes a generic decode recognition/validity/length change; those are product/platform execution dispositions, not generic decoder vectors.
- The other 83 active rows remain title-only and DEFERRED for detail. They are not declared irrelevant.
- Exact source/test qualification: run `47165267303` / job `144463671460`, commit `4d76c7b2a55f17ba1f540ad592477b212fd0910c`, **108/108**. Same-head Stage 7A run `47165267389` passed R2.6 170, R2.7.1–R2.7.10 158 and Stage 7A 23/23.

### Latest Stage 7A integrity proof

- Run `47166694946`, job `144468625355`, exact head `7608cfccf36f5a2257a77da92a72c5f813dd97ab`, SUCCESS.
- R2.6 170; R2.7.1–R2.7.10 158; Stage 7A 23/23; UTF-8 validation 135 repository files; evidence binding 122 tracked source/evidence files.
- Artifact `15754239829`, 12,040 bytes, SHA-256 `6268d2a42aa70cedfe07a90358e52414cf3bb90fe644bb3a4fac93a5c9403bd7`.

### Remaining hard gates

- Vendor source-use clearance for intended distribution remains DEFERRED. No permission is inferred from byte identity.
- Intel 835486-017US PDF remains not byte-pinned; HCC H-step remains unresolved. The 017US EDC errata table uses a B-Step column, while component-identification data maps UCC/XCC to physical B and HCC to physical H; do not transfer B-Step dispositions to HCC.
- 83 active 835486 summary rows remain title-only; full detailed errata closure is not complete.
- AMD APM Volumes 2/3 hashes are pinned; Volumes 1/4 are not independently byte-pinned and Volume 5 remains NDA restricted. No AMD source-use clearance.
- E.3.6.3-B schema contract is qualified 35/35; E.3.6.3-C derivation gate is qualified 13/13, but no normative vectors are eligible and corpus remains zero-entry / NOT_FROZEN.
- E.3.6.4 currently qualifies only internal Win64 string pointer/length calling convention; no exported native decoder ABI is present.
- Decoder A/B are not implemented; DPRB physical-read/guard-page/watchpoint qualification has not run. No complete Reverse Engineering qualification or release is claimed.
- PR #128 remains OPEN / DRAFT / UNMERGED. No merge or default-branch promotion occurred. No owner approval, signature or OWNER_ACCEPTED event is claimed.


## 2026-12-03 - A3.4.6-B source-use activity enforcement

- Starting branch/head: audit/h4-e36-2-decoder-contract / 0150e7b7f0da1eaed693ab2afa126e2ea1b081f9.
- A3.4.6-A source identity evidence is preserved: Intel SDM ten volumes at revision 093 are byte-pinned; AMD volumes 2 and 3 have historical independent byte pins. None of these hashes grants permission.
- Official Intel Terms of Use clauses 4.1.14, 4.1.16 and 4.1.17 restrict automated searching/scripts, text/data mining/metadata harvesting and systematic downloads. Clauses 6.4 and 8.1 restrict content/document uses. The SDM-specific notice has a narrow software-implementation statement; its relationship with the general terms for the public repository, commercial distribution and a public derived corpus remains NOT_ADJUDICATED.
- Official AMD APM 40332 Rev4.09 page 2 records no IP license, restrictions on unauthorized copying/distribution/other use, and a prohibition on reverse engineering/disassembly. AMD APM-derived reverse engineering is excluded pending independently established permission or new authoritative terms.
- Added the A3.4.6-B policy, PowerShell policy validator, four acquisition-disable tests, 26 source-scope assertions and dedicated Windows workflows.
- Intel and AMD acquisition scripts now throw a typed hard-stop before module/network initialization. Their workflows will be static-only and will not invoke acquisition scripts or upload source-acquisition artifacts.
- No owner attestation, signature, personal identity disclosure or financial commitment is required or inferred. No vendor permission is fabricated.
- No source-register hashes were added or promoted. Corpus remains zero-vector/NOT_FROZEN; Decoder A/B remain unimplemented and physical-read qualification NOT RUN.
- Exact-head Windows qualification of the new A3.4.6-B controls and simultaneous Stage 7A regression remains pending inspection.


## 2026-12-03 - A3.4.6-B exact-head Windows qualification

- Implementation commit: 32832452615d81068628c0901e15ca3ab779f345; final assertion-repair commit/current HEAD: 6e53c1e9e7458c1d3aca788132ca9c8c329e0bc1.
- First A3.4.6-B workflow attempts (run 47173598323 and 47173598338) found one test defect: the static check rejected any mention of the acquisition script filename, including an inert static inspection, instead of rejecting only an actual invocation. The assertion was narrowed to detect invocation syntax. No vendor download was executed in either failed or successful workflow.
- Final Intel workflow: run 47173761995, job 144493897925, SUCCESS on exact head 6e53c1e...; candidate/PDF guards 34/34; hostile evidence-manifest tests 18/18; source-activity tests 26/26; hard-disabled acquisition confirmed.
- Final A3.4.6-B workflow: run 47173762043, job 144493897917, SUCCESS on exact head 6e53c1e...; source-activity tests 26/26; network-disable tests 3/3; prior A3.4.6-A gate 20/20; no source network requests.
- Final AMD workflow: run 47173761978, job 144493897637, SUCCESS on exact head 6e53c1e...; AMD revision/PDF guards 42/42; evidence-manifest tests 15/15; source-activity tests 26/26; hard-disabled acquisition confirmed.
- Stage 7A run 47173598334/job 144493310813 completed SUCCESS on compiler code head 32832452615d81068628c0901e15ca3ab779f345: R2.6 170, R2.7.1-R2.7.10 158, Stage 7A 23/23, source encoding 139 files, R2.7.10 evidence binding 124 tracked inputs. The later 6e53c1e commit touched only the PowerShell source-activity test assertion; it did not change compiler, native backend, runtime or ABI source.
- Stage 7A evidence artifact: 15759795977, 12,201 bytes, SHA-256 61f4a5ca7192931556fbde723960ca2e6d8546f54b87fc0140fcc04a7cc80661.
- Source activity outcome: Intel and AMD acquisition scripts are hard-disabled before HTTP/module initialization; acquisition workflows contain static tests only and no source artifact upload. The previous Intel and AMD SHA-256 pins remain historical byte identity, not authorization.
- No owner approval, identity disclosure, personal signature or financial commitment was required or fabricated. No vendor permission was inferred.
- Remaining: full Intel catalog/errata/currentness and public distribution interpretation; AMD APM-derived reverse engineering remains excluded under its recorded notice pending a different authoritative source or permission; no vectors, corpus freeze, native ABI proof, Decoder A/B or physical-read test.


## 2026-12-03 - E.3.6.4-ABI exact qualification

- Exact workflow run 47174605094 / job 144496906070 on head 4b7dbc804d344be044d99a7ea471489736647839 completed SUCCESS.
- Internal Win64 string pointer/length test suite: 11/11 PASS. The real Sharnou compiler generated a 6,144-byte PE (SHA-256 10fea9a934e2fe148a08d3dd11eee2ee51a72987bc708067ce3323368832706e); SharnouPEVerify accepted it; runtime output was 3, 1, 0, 8, 12, 15.
- Metadata evidence artifact 15761025374: 1,443 bytes, SHA-256 cb444f80e9af50594d0115527599f73995f1adbc5a8e9fd8076a4dd8f863bbff. It contains exact compiler/verifier/test/fixture/PE hashes and explicit exclusion scope; the PE itself was not uploaded.
- ABI qualification is limited to internal Win64 GP-register pointer/length pairs in RCX/RDX, RDX/R8 and R8/R9 positions, real dereference, type/slot checking and 32-byte home-space usage.
- Exported C ABI, stack arguments, varargs, FP/vector argument ABI, exception/unwind interoperability, decoder semantics and DPRB remain unqualified.


## 2026-12-03 - E.3.6.4-ABI exact evidence and Stage 7A regression

- ABI workflow run 47174605094 / job 144496906070 passed 11/11 on code head 4b7dbc804d344be044d99a7ea471489736647839.
- Real Sharnou-generated PE: 6,144 bytes; SHA-256 10fea9a934e2fe148a08d3dd11eee2ee51a72987bc708067ce3323368832706e. SharnouPEVerify and actual runtime passed. Runtime output: 3, 1, 0, 8, 12, 15.
- Metadata evidence artifact 15761025374: 1,443-byte ZIP; SHA-256 cb444f80e9af50594d0115527599f73995f1adbc5a8e9fd8076a4dd8f863bbff. It contains abi-qualification-evidence.json, not the generated PE.
- Scope: internal Win64 four-GP-slot string pointer/length; RCX/RDX, RDX/R8 and R8/R9 placements; dereference, typed parameter diagnostics and 32-byte home space. Excludes external C entrypoints, stack arguments, varargs, FP/vector ABI, exception/unwind and all decoder semantics.
- Stage 7A workflow run 47174604981 / job 144496905509 passed on the same code head: R2.6 170; R2.7.1-R2.7.10 158; Stage 7A 23/23; evidence binding 124 tracked inputs. Artifact 15759726815, 12,205 bytes, SHA-256 9a0ddaab2e13eaf7c09ae7318831e034dd30270b49490969d07ab454b2fa0807.
- Current head 4126345c6bcce8c2078733208aa24875e540a25d adds only documentation/state updates after those code tests. No compiler/runtime source changed after the ABI and Stage 7A exact-head runs.


## 2026-12-03 - Final current-head regression snapshot

- Current branch HEAD: `c826cb78c0521ed248ee8e5e866ec6f0f0b5886d`.
- Stage 7A exact-head Windows run `47175142303` passed: R2.6 170; R2.7.1-R2.7.10 158; Stage 7A 23/23; R2.7.10 evidence binding 124 tracked inputs. Evidence artifact `15759902079`, 12,201 bytes, SHA-256 `3b73866021c18d7cff74d097d9e4c0f607e1a164857c561d331e05934cca1e0e`.
- The ABI workflow was repeated on source head `4126345c6bcce8c2078733208aa24875e540a25d` (run `47174929945`, job `144498059907`): 11/11, Sharnou-generated PE + verifier + runtime passed, evidence metadata artifact `15758244976` (1,442 bytes; SHA-256 `12ffe85d410f21c3f79f82d1e1543aaea3fa260d7344003a042bc4aa8a7baeb9`). The compiler script, verifier and ABI test script blobs remained identical to the tested 4b7dbc... head. The later c826... commit is documentation/session state only.
- Exact ABI limits remain as documented: internal Win64 four GP register slots only. No full external C ABI/stack/varargs/FP/vector/unwind interoperability claim.
- A3.4.6-B source-acquisition safety and Intel/AMD static workflows passed on exact code/test head `6e53c1e9e7458c1d3aca788132ca9c8c329e0bc1`; their downstream documentation commits did not alter those tested scripts/workflows.
- The full Reverse Engineering system is not complete: no permissible, fully reviewed normative vector corpus; no Decoder A/B; no DPRB physical-read test; Intel catalog/errata/currentness/source-use and HCC stepping gaps remain; AMD APM derived scope remains excluded.


## 2026-12-03 - Latest exact-head Stage 7A requalification

- Current code/test head for run: `6c8a717c7e80868a472e01f4e0790e0ff2e39ac1`.
- Run `47175817713` completed SUCCESS. R2.6: 170; R2.7.1-R2.7.10: 158; Stage 7A: 23/23; encoding scan: 139 repository files valid UTF-8 without BOM; R2.7.10 exact-head evidence binding: 124 tracked inputs.
- Evidence artifact `15760203308`, 12,201 bytes, SHA-256 `3b43c490d7c5cc1f8265329a5263b5a92b91db644a0119aaa1b89a99bf68c606`.
- This requalification follows the A3.4.6-B source activity controls and E.3.6.4 internal ABI qualification. It is compiler regression evidence, not decoder qualification.


## 2026-12-03 - Current exact-head regression and E.3.6.4-EXPORTED gate

- Exact tested PR head before the new ABI specification: `823b6b5efa8b9f65f556dadeda4951e9f0b99a79`.
- Windows Stage 7A workflow: run `47176175099`, job `144502523471`, SUCCESS, with `workflow_run.head_sha` matching that exact commit.
- Qualification on that tested head: R2.6 **170/170**; R2.7.1-R2.7.10 **158/158**; Stage 7A **23/23**; UTF-8/no-BOM repository scan **139/139**; R2.7.10 evidence binding **124 tracked files**. All eight required workflow steps succeeded.
- Evidence artifact `15761780692`, 12,205 bytes; GitHub digest `sha256:252c2124f5328cccb1eea5f685ea24d1d57adecf812bcb359d3f66a2019c1b34`.
- This is compiler/schema/contract regression qualification only. It does **not** execute Decoder A/B, freeze the vector corpus, prove native exported decoder entrypoints, or execute DPRB physical-read tests.
- Added `Docs/H4.0-E.3.6.4-EXPORTED-Native-Decoder-ABI-and-DLL-Qualification.md` in documentation commit `11f760ebf8b52bd852bcd8daadefe491d746c0ba`. This is a specification only, explicitly NOT IMPLEMENTED. It defines a bounded four-register-slot C ABI probe using synthetic data, a Sharnou-generated PE32+ DLL, strict exports/PE verification, safe span access, and a host-call test without a secondary compiler. Exact-head Windows qualification is required after all status/document updates.
- Static review of `Stage0/SharnouCompiler.ps1` and `Tools/SharnouPEVerify.ps1` confirms the current writer/verifier implement an EXE profile (four sections: `.text`, `.rdata`, `.idata`, `.reloc`) and no exported decoder ABI. The internal Win64 String pair pass must not be described as DLL/export qualification.
- Normative-source boundary remains a hard independent gate: Intel's SDM notice contains a narrow software-implementation statement for Intel products, while the Intel website Terms include restrictions on automated searches, mining/systematic downloads and non-personal/non-commercial document use. Their application to public/commercial code and a derived public corpus remains NOT_ADJUDICATED; no legal conclusion or permission is inferred. AMD APM-derived RE remains EXCLUDED under the recorded 40332 Rev4.09 terms pending authoritative permission or new controlling terms. Acquisition workflows remain hard-disabled.
- Corpus remains 0 vectors / NOT_FROZEN; source scope PARTIAL; source use NOT_ADJUDICATED; Decoder A/B NOT IMPLEMENTED; DPRB hardware physical-read proof NOT RUN. No owner attestation, personal signature, identity disclosure, approval or declaration is required or fabricated. PR #128 remains OPEN / DRAFT / UNMERGED.

### Next engineering sequence

1. E.3.6.4-EXPORTED-1: PE32+ DLL profile, export-directory builder and independent strict verifier; retain the existing EXE profile.
2. E.3.6.4-EXPORTED-2: explicit Sharnou export declarations and the exact `string input, string output -> int32` C ABI profile.
3. E.3.6.4-EXPORTED-3: checked span read/write intrinsics and synthetic-only memory-boundary regressions.
4. E.3.6.4-EXPORTED-4: real Windows PowerShell 5.1 host load/GetProcAddress/invocation, high-address pointers, exact capacity and re-entrancy tests without Add-Type or any external compiler.
5. E.3.6.4-EXPORTED-5: exact-head Windows evidence. Only then can the exported ABI be considered qualified.

The normative-source/corpus gate is independent and remains blocking for decoder semantics. After a legitimate source scope and frozen corpus exist, implement Decoder A and Decoder B independently, then run DPRB against both real exports and complete final differential/PE integration qualification.


## 2026-12-03 — E.3.6.4-EXPORTED-1 exact-head Windows qualification

**Disposition: PASS — PE32+ DLL writer and strict export-verifier profile qualified on exact source/test head.** This is EXPORTED-1 only; it does not qualify an externally invoked ABI or any decoder.

- Exact tested HEAD: `bc2c7d8391b9c471c86ed210f3ba8a9b625cfeba`.
- Stage 7A workflow [47185628480](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47185628480), job `144536675005`: SUCCESS; `workflow_run.head_sha` equals the exact HEAD.
- DLL profile workflow [47185628492](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47185628492), job `144536793002`: SUCCESS; same exact HEAD.
- Stage 7A regression: **23/23 PASS**. R2.6: **170/170 PASS**. R2.7.1–R2.7.10: **158/158 PASS**. UTF-8/no-BOM scan: **142/142 files**. R2.7.10 evidence binding: **124 tracked inputs**.
- DLL profile/adversarial suite: **26/26 PASS**. Internal String pointer/length ABI regression: **11/11 PASS**. EXE control test compiled, passed the original EXE verifier, and ran with output `17`.
- Sharnou emitted an actual 4,096-byte AMD64 PE32+ DLL. SHA-256: `8b7cddc6c301cd8cdc0546d52b6a2b1b117657e753b568bb54ac09a0f48759d0`. It has five sections including read-only `.edata`, two deterministic named exports, an `IMAGE_FILE_DLL` characteristic, a no-side-effect TRUE entrypoint, and no OS imports in the EXPORTED-1 profile. Independent `SharnouPEVerify -ImageKind DynamicLibrary` passed.
- Hostile verifier tests reject missing DLL/export flags/directories, malformed table offsets, invalid/duplicate ordinals, duplicate/unsorted names, forwarded or invalid function RVAs, unterminated export names, a modified entrypoint, and an injected import directory.
- DLL qualification artifact [15765194973](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47185628492/artifacts/15765194973): 2,588 bytes; SHA-256 `d47b5fba773809f91df4341f3efe1d469ecabd6810f72f69b9af649ce67b43ca`. The artifact contains the built DLL, EXE control and qualification JSON.
- Stage 7A exact-head evidence artifact [15764617453](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47185628480/artifacts/15764617453): 12,199 bytes; SHA-256 `38f1728cf7e50f419fae897acba78b0e52fa7f757b7c85712f89f45577aa973f`.

### Preserved prequalification failures and repairs

- Run `47185326195` and DLL run `47185326397` failed because PowerShell parsed `$outputLabel:` as an invalid variable reference; the output label interpolation was corrected to `${outputLabel}:`.
- DLL run `47185504625` then reached 25/26 tests. The remaining failure was in the hostile test's poison-RVA constant conversion, not in generated PE validation. The test now builds the value using an explicit UInt32 maximum-minus-15 expression.
- Final exact-head runs `47185628480` and `47185628492` passed all required steps. The earlier failed attempts remain preserved as historical evidence.

### Boundary and next gate

EXPORTED-1 qualifies the writer, export directory and PE verifier. It does **not** execute the DLL via `LoadLibraryW`/`GetProcAddress`, and it does not prove the exported ABI end-to-end. The current synthetic exports exercise internal string equality only. No Decoder A/B, instruction semantics, normative vectors, corpus freeze, or DPRB physical-read proof is claimed.

Next: **E.3.6.4-EXPORTED-4 — real Windows host invocation** using in-box PowerShell/.NET interop, without `Add-Type` or a secondary compiler. Validate high-address input/output pointers, exact pointer/length register marshalling, null/zero-length inputs, return values, re-entrancy, and repeated calls. Keep the exported probe synthetic-only. EXPORTED-2/3 (closed source declaration/ABI and safe span intrinsics) and EXPORTED-4/5 remain separate completion gates.

The normative-source and corpus gate remains independent: Intel public/commercial source-use and derived-corpus scope is NOT_ADJUDICATED; AMD APM-derived RE remains EXCLUDED; corpus remains 0/NOT_FROZEN; Decoder A/B remain NOT IMPLEMENTED; DPRB remains NOT RUN. Overall Reverse Engineering remains INCOMPLETE. PR #128 remains OPEN / DRAFT / UNMERGED.


## 2026-12-03 — E.3.6.4-EXPORTED-1 through EXPORTED-5 exact-head Windows qualification

**Disposition: PASS — bounded synthetic DLL/export/host/span qualification complete.** This is not Reverse Engineering system completion and does not qualify an instruction decoder.

- Exact tested HEAD: `510517dc642d4d78f6050ca4d5c613a0019e87f3`.
- Stage 7A/cross-artifact run [47189309644](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47189309644), job `144550042583`: SUCCESS on that exact HEAD.
  - R2.6: **170/170**
  - R2.7.1–R2.7.10: **158/158**
  - Stage 7A: **23/23**
  - UTF-8/no-BOM: **143/143 files**
  - Exact R2.7.10 evidence binding: **124 tracked inputs**
  - Artifact `15765648084`: 12,195 bytes; SHA-256 `7f6fa5250acfb3f26baaa5006cb95547bc69dd59f67d951f67fcb5b6acfe1ed9`.
- DLL/export/host workflow [47189309041](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47189309041), job `144550058079`: SUCCESS on the same exact HEAD.
  - DLL export writer/verifier/adversarial tests: **26/26**
  - PowerShell 5.1 real host invocation + span/guard-page tests: **33/33**
  - Internal String pointer/length ABI regression: **11/11**
  - EXE compatibility build/verify/run: **PASS**, output `17`
  - Stage 7A in this workflow: **23/23**
  - DLL: 7,168 bytes; SHA-256 `0455aaa4d42f8497c84fb52d1bf6b0ce972e14e7ccd66811b35090ad429f4bbf`.
  - DLL workflow artifact `15765637997`: 4,390 bytes; SHA-256 `a4c87e988066ad3cff2cde0ca614a9a100a1259e3fb711bdba2ca9661283175e`.

### Native span and guard-page results

- Ten synthetic span-related named functions plus the two A/Z controls resulted in **13 named exports** in the generated PE32+ DLL.
- `sh_span_read_u8`: validates non-null lower-canonical user pointer, representable complete span endpoint, signed nonnegative index, caller length, and index < 15 before reading; returns byte 0–255 or -1.
- `sh_span_write_u8`: validates pointer, representable span endpoint, signed nonnegative index, output capacity, and byte value 0–255 before writing one byte; returns 1 or -1.
- Host allocated real unmanaged memory above 4 GiB, loaded the DLL with `LoadLibraryW`, resolved exports with `GetProcAddress`, and invoked real delegates. Null pointers, zero lengths, negative/out-of-range indices, offset 15, value 256, pointer-endpoint overflow and valid byte writes were tested.
- A two-page Windows allocation was created with `VirtualAlloc`; its second page was made `PAGE_NOACCESS` with `VirtualProtect`. Tests successfully read/wrote the final accessible byte and rejected reads/writes at the protected architectural-window and caller-request boundaries without an access violation.
- Eight concurrent native span reads returned independent deterministic values. 256 repeated calls also remained deterministic.

The existing executable output mode remained default and unchanged in its control fixture. Both full Stage 7A/cross-artifact and DLL/host workflows passed on the same exact source HEAD, with separate evidence artifacts.

### Qualification boundary

This completes **E.3.6.4-EXPORTED-1 through EXPORTED-5** only for the synthetic ABI/span probes. It is not a decoder implementation, instruction semantics qualification, normative vector corpus, or DPRB qualification against Decoder A/B. The guard-page checks here exercise the checked span primitives, not the future calibrated DPRB hardware-watchpoint matrix. Exception/unwind interoperability, stack arguments, varargs, FP/vector calling convention and general-purpose arbitrary memory access remain outside the qualified scope.

Normative-source blockers remain unchanged: Intel public/commercial source-use and derived-corpus distribution NOT_ADJUDICATED; Intel catalog/current revision/errata/applicability PARTIAL; AMD APM-derived RE EXCLUDED pending authoritative permission or changed controlling terms. Acquisition workflows remain hard-disabled. Corpus 0 / NOT_FROZEN; Decoder A/B NOT IMPLEMENTED; DPRB against actual decoder exports NOT RUN; final differential and PE-analysis integration NOT COMPLETE.

**Overall Reverse Engineering remains INCOMPLETE.** PR #128 remains OPEN / DRAFT / UNMERGED. No owner attestation, personal signature, or approval is required or fabricated.


## 2026-12-03 — Final documentation-bearing DLL and span-ABI qualification head

- Exact qualified HEAD: `54d8641a68bf59c6fe583a8a54592aea63b76096` on `audit/h4-e36-2-decoder-contract`; PR #128 remains OPEN / DRAFT / UNMERGED.
- Stage 7A/cross-artifact run `47190008754`, job `144552574178`: SUCCESS on exact HEAD. R2.6 170/170; R2.7.1-R2.7.10 158/158; Stage 7A 23/23; UTF-8/no-BOM scan 143/143; R2.7.10 evidence binding 124 tracked inputs. Artifact `15765908349`, 12,201 bytes, SHA-256 `cfdb5074630c79a75a40d9a57968f081925ecb0361a8bd422097c8fb862895b1`.
- DLL/host/span run `47190008723`, job `144552574476`: SUCCESS on the same exact HEAD. DLL/export writer/verifier/adversarial suite 26/26; PowerShell 5.1 host/span/PAGE_NOACCESS suite 33/33; internal Win64 String ABI 11/11; EXE compatibility control PASS, output `17`; Stage 7A 23/23.
- Sharnou-generated DLL: 7,168 bytes, SHA-256 `0455aaa4d42f8497c84fb52d1bf6b0ce972e14e7ccd66811b35090ad429f4bbf`, 13 named synthetic exports. Artifact `15765848244`, 4,388 bytes, SHA-256 `114ca84d0bf5aae799cdddcb64449ec6e61717a1b2a25be244d112ff065eaaf9`.
- The EXE profile remains the default and was independently built, PE-verified and run. This is a bounded compatibility control, not a claim that every historical EXE is byte-identical.
- Current A3.4.4 inventory: 103 summary rows, 102 active; 25 targeted public-HTML detail screens; 77 active rows remain without a targeted detail screen. The 19-row title-triggered subset and 83-row no-title-cue category are a separate title heuristic; six additional rows received targeted detail review. The 835486 PDF remains not byte-pinned, HCC H-step applicability unresolved, and source-use permission not adjudicated.
- Overall RE remains INCOMPLETE: Intel catalog/currentness/errata/applicability PARTIAL; Intel public/commercial source-use and derived-corpus distribution NOT_ADJUDICATED; AMD APM-derived RE EXCLUDED; corpus 0 / NOT_FROZEN; Decoder A/B NOT IMPLEMENTED; DPRB against actual decoder exports NOT RUN; final differential/PE-analysis integration NOT COMPLETE. Source acquisition remains hard-disabled. No owner attestation, personal signature, or approval has been required or fabricated.


## 2026-12-03 — Next-milestone architecture and source-boundary adjudication

- Documentation-bearing starting HEAD: `5f1af33bf30385c4c0fcf5854b97f0828c7df214`; resulting documentation commit recorded below.
- Windows exact-head requalification on `5f1af33bf30385c4c0fcf5854b97f0828c7df214`: DLL/host run `47193956232` SUCCESS (PE DLL/export 26/26; PS 5.1 host/span/PAGE_NOACCESS 33/33; internal String ABI 11/11; EXE compatibility PASS/output `17`; Stage 7A 23/23); Stage 7A/cross-artifact run `47193956408` SUCCESS (R2.6 170/170; R2.7.1–R2.7.10 158/158; Stage 7A 23/23; encoding scan 143/143; evidence binding 124 inputs). Artifacts: DLL profile `15770120291`, SHA-256 `e6eb5dfb618a1bba4db04281f1ab2ac868d8db04d6f28b5a9145fa91a0c5b996`; evidence binding `15769006377`, SHA-256 `3ac022969d44d813797efe4f4a60965626fe24d8c3d43df542bac9997e592524`.
- Added dependency-ordered next milestones E.3.6.5–E.3.6.11. These are PLANNED, not implemented or passed.
- Source-use adjudication cannot be resolved by a compiler test or an AI assertion. Intel's published website terms prohibit automated searches/scraping without prior written permission, text/data mining/metadata harvesting, systematic collection, and generally restrict document use to informational/non-commercial personal use absent express written permission. Accordingly automated Intel acquisition remains disabled; public page visibility is not treated as permission for a commercial product or a distributed derived corpus. See official Intel Terms of Use and the specific document revision links in the milestone plan.
- The new first gate is a documented, independently reviewable scope decision with three valid outcomes: (A) written permission/license covering the exact activities and distribution; (B) an independently sourced and genuinely licensed alternative specification with provenance; or (C) exclusion/narrowing of the ISA/product claim. No owner attestation or fabricated approval.
- AMD APM-derived RE remains excluded. No decoder vectors were generated. Corpus remains 0/NOT_FROZEN; Decoder A/B NOT IMPLEMENTED; DPRB against actual decoder exports NOT RUN; final integration NOT COMPLETE.
- Issue #8 must reflect this snapshot; new actionable source-scope issue is created by the same change set. Overall Reverse Engineering remains INCOMPLETE.

- **E.3.6.5 blocker tracking:** Issue #133 created for source-by-source permission scope, derived-corpus distribution, independent qualified review, and fail-closed exclusion/alternative-source outcomes. Issue is OPEN / BLOCKED; no rights decision has been asserted.


## Latest authoritative Reverse Engineering addendum — 2026-12-03

This addendum supersedes older E.3.6.5 next-path references above.

- Canonical execution roadmap: `Docs/H4.0-E.3.6.5-to-E.3.6.12-Execution-Roadmap.md`.
- E.3.6.5.1 candidate triage: `Docs/H4.0-E.3.6.5.1-Alternative-Oracle-Candidate-Audit.md`; machine record `Docs/H4.0-E.3.6.5.1-Alternative-Oracle-Candidate-Audit.json`.
- E.3.6.5.1-A candidate discovery/classification is COMPLETE. ISA Database x86 and x86-64.net remain LIMITED reference leads; BinPrey vectors are empirical hardware observations only; Intel XED is corroborative only. No candidate is admitted to the normative corpus.
- Exact license/notice/data hashes, contributor rights, immutable dataset snapshot and independent review are incomplete. E.3.6.5.1-B is the next executable target. Candidate data must not be downloaded/ingested into CI or corpus generation before file-level eligibility is established.
- Vendor-source acquisition remains hard-disabled. Intel SDM-derived corpus input remains excluded pending separate source/activity authorization. AMD APM-derived reverse engineering remains excluded.
- E.3.6.5.1 machine validator and Windows workflow were added. Dedicated run 47200876094 completed SUCCESS on commit 699726c4ab866e24b01b37a68ccbaa1b10737753. Stage 7A/cross-artifact run 47200875805 was in progress after its encoding, R2.6, R2.7 and Stage 7A test steps passed; exact-head workflow evidence generation and final conclusion must be checked separately.
- Corpus remains 0 / NOT_FROZEN; Decoder A/B NOT IMPLEMENTED; DPRB actual decoder exports NOT RUN; overall Reverse Engineering INCOMPLETE. PR #128 remains OPEN / DRAFT / UNMERGED.


## Exact-head qualification update — E.3.6.5.1 — 2026-12-03

The corrected E.3.6.5.1 implementation/test head `b4436b2a2687ccd1150e195483617d0f9bbb8ef7` is qualified by both Windows workflows:

- Dedicated E.3.6.5.1 gate [47201176715](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47201176715), job `144592920210`: SUCCESS; **14/14** adversarial tests; committed six-source audit validator passed; normative allowlist = 0.
- Stage 7A/cross-artifact [47201176737](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47201176737), job `144592921477`: SUCCESS; UTF-8 149 files, R2.6 170, R2.7.1–R2.7.10 158, Stage 7A 23/23, exact evidence binding 124 inputs.
- Evidence artifact 15771188338: 12,204 bytes; SHA-256 `03822bedf2d386737765c8f2bf33ab0d95e19877c4bb342363eff5915cdf124b`.

These qualify the audit validator and existing compiler regression only. E.3.6.5.1-A is complete; E.3.6.5.1-B is next. No candidate data was downloaded or ingested. The normative corpus remains 0 / NOT_FROZEN; Decoder A/B remain NOT IMPLEMENTED; DPRB against actual exports remains NOT RUN; overall Reverse Engineering remains INCOMPLETE.


## Latest source-pin refinement — 2026-12-03

- Exact pinned LICENSE file SHA-256 values have been added for XED, LLVM, Clang and x86Tester. The machine-readable record distinguishes Git blob IDs from raw UTF-8 file SHA-256 values.
- ISA Database's current publisher manifest is snapshot 2026-11-25: 6,691 total records, 957 x86 records and 927 mnemonics. The publisher's x86.json digest is captured but not independently verified; LICENSE/NOTICE/manifest raw hashes remain missing. Its semantic correctness is explicitly not measured; treat it only as a secondary reference.
- x86-64.net's about page is updated 2026-11-11 and describes insn.json as 4.9 MB. Its XED and Clang upstream LICENSE files are pinned; the site-served insn-NOTICE.txt, insn.json hash and byte identity of the site's license copies remain unpinned. AMD PPR-derived CPU-data remains excluded.
- BinPrey dataset page shows 18 CPU subsets, 3 contributors, 196,698,992 rows and 995 MB. x86Tester generator LICENSE hash is pinned; dataset contributor rights and per-Parquet hashes remain unresolved.
- E.3.6.5.1-B.0 is complete only for the listed upstream LICENSE files. B.1/B.2 remain outstanding; no candidate data files were downloaded or ingested. Immediate next target: B.1/B.2 publisher license/NOTICE and immutable dataset artifact pinning, followed by B.3 field-level source partition and B.4 independent activity review.
- Corpus remains 0 / NOT_FROZEN; Decoder A/B NOT IMPLEMENTED; DPRB actual exports NOT RUN; overall Reverse Engineering INCOMPLETE. Existing qualification at HEAD 75a3f479... is not qualification for this new update commit.


## E.3.6.5.1-B source-pin update — exact-head CI result

Commit `967ece98c7a2221b1cd73176b1dc14416b5f26cb` passed all three Windows workflows on its exact head:
- Eligibility gate run 47203585372/job 144601560040: SUCCESS, 14/14 adversarial tests, six source entries, normative allowlist 0.
- Stage 7A/cross-artifact run 47203585099/job 144601563138: SUCCESS, 149 UTF-8 files, R2.6 170, R2.7.1–R2.7.10 158, Stage 7A 23/23, evidence binding 124 inputs. Artifact 15772428449, 12,199 bytes, SHA-256 `0e9feb80f4e413b8cdc21a18266d615ea8b50fa286799c148b5479c407cd3a47`.
- DLL/export run 47203585201/job 144601560704: SUCCESS, export tests 26/26, host/span tests 33/33, String ABI 11/11, Stage 7A 23/23. Artifact 15771154870, 4,388 bytes, SHA-256 `ed3e4cf0b35e68dd216af848d9664159c9b029b290690af81c2c30617c284131`.

The result qualifies E.3.6.5.1 audit/validator and existing compiler regression only. No source rights or decoder qualification is implied. Next action: E.3.6.5.1-B.1/B.2 under Issue #136.


## 2026-12-03 — E.3.6.5.1-B.1/B.2 capture hardening handoff

**Starting repository HEAD:** `4d37f613d80a26e54028f60fdcae5c9bcc4a17f7` on `audit/h4-e36-2-decoder-contract`.

A revised local implementation package was generated at `/mnt/data/E3.6.5.1-B1-B2-Metadata-Pin-Implementation-REVISED.zip` (SHA-256 `b212d45ed3517c408ac6cabf1429a1f8525d1cefbce09f937cb2452e73d3a7d2` is tracked in the ChatGPT file artifact reference; the full package digest is available in the handoff manifest). It is **not pushed to the repository** and must not be described as present on the branch.

Corrections in the revised handoff:
- Replaced Hugging Face metadata `resolve/<commit>/...` URLs with the pinned `raw/<commit>/...` route; redirect following remains prohibited.
- Reduced the sum of fixed per-file response bounds to 496 KiB under the 512 KiB aggregate cap and added an invariant test.
- Tightened the x86-64.net LLVM license-copy check to accept only the exact LLVM B.0 LICENSE.TXT digest; the distinct Clang LICENSE digest cannot substitute.
- Changed legal-text checks to strict UTF-8, failing closed on malformed bytes.
- Added a required-metadata acquisition status separate from rights approval. Missing any required endpoint now makes capture exit 3; the workflow is set to preserve the report artifact with `if: always()` while the workflow remains failed.

**Local verification:** 23/23 offline tests PASS; Python bytecode compilation PASS; workflow YAML parse PASS. These are local Linux/container results, not Windows CI.

**Local live-capture attempt:** all 11 allowlisted metadata requests failed before an HTTP response because the execution container resolver returned `gaierror`; response bytes = 0. The capture command correctly exited 3 with `REQUIRED_METADATA_CAPTURE_INCOMPLETE`. Offline report structural validation exited 0. No instruction dataset, JSON instruction payload, Parquet, LFS/Xet object or archive was requested, parsed or retained.

**Current acceptance boundary:** B.1 metadata identities remain NOT CAPTURED; B.1 substantive rights/provenance remains OPEN; B.2 remains BLOCKED; normative allowlist 0; corpus 0 / NOT_FROZEN; Decoder A/B NOT IMPLEMENTED; DPRB against actual decoder exports NOT RUN; overall Reverse Engineering INCOMPLETE. The prior exact-head compiler regression remains valid only for its previously qualified commits and does not qualify this unpushed package.

**Next engineering action:** integrate the revised package into this branch, run the new publisher-capture workflow and all existing E.3.6.5.1 eligibility, Stage 7A/cross-artifact and DLL/export regression gates on one exact Windows HEAD, then inspect the uploaded metadata report. Any missing/redirected/oversized required metadata endpoint must fail the capture job and be corrected without following redirects. Keep Issue #136 open until exact publisher byte pins and independent activity/provenance review are complete. B.2 stays disabled until the separate activity-scope gate clears.


## 2026-12-03 — E.3.6.5.1-B.1.P.2 hardened implementation handoff

**Inspected base:** f2f38a6c5963322c9929f18a4502c00c77eac22d on audit/h4-e36-2-decoder-contract. The hardened source package remains local and has not been committed. PR #128 remains OPEN / DRAFT / UNMERGED; Issue #136 remains OPEN.

**Local package:** E3.6.5.1-B1-B2-Metadata-Pin-Implementation-HARDENED.zip, SHA-256 905c8e999c51a276156767b66417a028a271962c4969471a5f34999a723704a9. Companion action: E.3.6.5.1-B1-P2-NEXT-ENGINEERING-ACTION.md, SHA-256 a877b641097d4999bdf70fe1483670bb3e5595dba210dc7e94c5bb17c512e292.

**Corrections made:** strict UTF-8 for the BinPrey card and ISA NOTICE; duplicate-key and nested-shape checks for ISA manifest JSON; closed-schema and URL/role/required/final-URL binding for report rows; canonical order and strict HTTP/status/count/digest/header/UTC/aggregate checks; cross-checks for exact XED and LLVM B.0 hashes; status-report anti-spoof checks; and distinct exit outcomes for missing required HTTP capture (3) versus required content/identity failure (4). No successful row may claim a final URL different from its requested allowlisted URL.

**Local qualification:** 37/37 offline publisher-capture tests PASS; py_compile PASS; YAML parse PASS; ZIP/file checksums PASS. The existing repository's 14 source eligibility tests remain intact; expected integrated discovery is 51 tests but has not yet run in the actual checkout. A fresh local metadata-only attempt across 11 URLs failed at DNS resolution (gaierror) before HTTP response: 0 responses, 0 bytes, exit 3. The report itself passes structural validation. This is not publisher availability evidence and not Windows qualification.

**Immediate next action:** E.3.6.5.1-B.1.P.2 — exact-head Windows publisher-metadata capture qualification. Apply the archive on the current branch after verifying/reconciling head drift, preserve existing source eligibility and audit files, run the combined suite, commit, run capture/eligibility/Stage 7A/DLL regression workflows on one final head, inspect the report and artifact digest, and bind only observed metadata hashes. Re-run all relevant workflows after any evidence-binding commit.

**Hard safety boundary:** no ISA x86.json, x86-64.net insn.json, BinPrey Parquet/Xet/LFS, archive, instruction record, or vendor-source payload was requested or ingested. The publisher-declared ISA x86 data digest remains NOT independently verified. B.1 rights/provenance is OPEN / NOT ADJUDICATED, B.2 BLOCKED, normative allowlist 0, corpus 0 / NOT_FROZEN, Decoder A/B NOT IMPLEMENTED, DPRB against actual exports NOT RUN, and overall Reverse Engineering INCOMPLETE.


## 2026-12-04 — E.3.6.5.1-B.1.P.2.1 exact-head Windows execution

The four publisher-pin implementation paths are integrated on feature branch `audit/h4-e36-2-decoder-contract`. Final integration source head before this evidence note: `10d1d055f155d079029adc1c1c85ed6327695aef`.

- Integrated Windows offline suite: **51/51 PASS**, 0 failures, 0 skips. Run `47231050034`, job `144697914400`, Windows Server 2025. The run verified the pinned package SHA-256, preserved the three source-eligibility/audit blobs, exact target base, Python compilation, eligibility CLI and committed three-file candidate integration. The workflow file was then added in a second commit using the GitHub repository connector because the Actions job token does not hold `workflows` permission.
- Publisher metadata capture: run `47231179639` on exact head `10d1d055f155d079029adc1c1c85ed6327695aef`; nine required endpoints returned bounded HTTP 200; structural report validation PASS; content gate FAIL (exit 4) because the site-served `llvm-LICENSE.txt` SHA-256 equals the pinned Clang subdirectory license rather than the distinct pinned LLVM root `LICENSE.TXT`. Two optional BinPrey LICENSE/NOTICE paths returned 404. Report SHA-256 `cbebbe63bcd7d7d5988540cc1cebfd7bc26f5eda922f290d60170c0982ad7232`, artifact `15785203611`, ZIP SHA-256 `add587d1e4534273cd6b5c31aa4023717c3a7a3e65f396e34dad8d635c6def41`.
- Source-eligibility workflow: run `47231179542` on exact head `10d1d055f155d079029adc1c1c85ed6327695aef`, SUCCESS.
- Stage 7A/cross-artifact workflow: run `47231179528` on exact head `10d1d055f155d079029adc1c1c85ed6327695aef`, SUCCESS; R2.6, R2.7.1–R2.7.10, native control-flow and exact-head evidence-binding all passed. Artifact `15786706702`, 12,200 bytes, ZIP SHA-256 `050928002f90725a3ec491cf87e9b2c6b6adf3c492590884c224bbb046cb0c58`.
- PE32+ DLL/export workflow did not trigger on this four-file integration because its push path filter excludes E.3.6.5.1 files. The last known successful run `47213492333` is on predecessor head `82e0492d...`; it is not exact-head evidence for this integration.

The capture failure is an observed publisher-copy identity discrepancy, not a test-suite failure and not license adjudication. The contract and source-audit evidence record preserve the mismatch without relaxing the content gate.

PR #128 remains OPEN / DRAFT / UNMERGED. B.1 rights/provenance remains unresolved; B.2 remains blocked; no dataset payload was requested or ingested; corpus remains 0 / NOT_FROZEN; Decoder A/B and DPRB remain unqualified.


## 2026-12-04 — E.3.6.5.1-B.1.P.2.2 source-path mapping correction

The exact-head Windows metadata capture on `6290850363decce7f5945a8394b6705b1d670b30` revealed that the site endpoint named `llvm-LICENSE.txt` served 15,140 bytes whose SHA-256 matches the pinned LLVM Project subdirectory file `clang/LICENSE.TXT`, not the distinct 15,141-byte repository-root `LICENSE.TXT`. The prior comparator bound the site endpoint to the wrong upstream path for the publisher's declared source data.

The publisher's About page states that its C intrinsic data comes from Clang's x86 headers at Clang 23.1.2 commit `85ac560262434c9ccfc0c183ec22d4138ed647fb` and that the intrinsic lists/signatures are derived from those headers. At that commit, the pinned `clang/LICENSE.TXT` is 15,140 bytes, SHA-256 `ebcd9bbf783a73d05c53ba4d586b8d5813dcdf3bbec50265860ccc885e606f47`, Git blob `24806ab4c9eb291db4d28e159901f7a0901b9fd1`. The publisher response has the same exact byte count and digest. The LLVM root file remains separately pinned at 15,141 bytes, SHA-256 `8d85c1057d742e597985c7d4e6320b015a9139385cff4cbae06ffc0ebe89afee`.

This is a source-path/byte-identity mapping correction only. It is not a legal opinion, a rights-chain grant, or approval of any dataset use. The capture comparator and tests are being updated to require the Clang source-subtree digest for that site endpoint, and a new exact-head Windows capture is required.

The updated regression suite now has **38 publisher-capture tests + 14 source-eligibility tests = 52 integrated tests**. The next exact-head run must record all 52 tests, metadata response hashes, the corrected license-copy check, the two optional BinPrey 404s if still observed, and the capture report artifact hash.

B.1 remains PARTIAL_BLOCKED pending the new capture plus independent ISA NOTICE/field review, BinPrey contributor-rights reconciliation, and activity-scope adjudication. B.2 remains BLOCKED_NO_DATA_FETCH_OR_HASH_ATTEMPTED. No candidate dataset payload has been requested or ingested. Normative allowlist and corpus remain zero / NOT_FROZEN. Decoder A/B and DPRB remain unqualified.


## 2026-12-04 — B.1 source-path comparator regression repair

The first Windows requalification attempt on commit `62a8570377512a87d09bc40b83be8658720d0b6e` exposed an incomplete comparator migration: `REQUIRED_CONTENT_CHECKS` used the new Clang-subtree check identifier, but the detached-report validator's closed check-name set and digest-binding assertion still referenced the superseded LLVM-root comparison. The 52-test run therefore failed four adversarial report-validation cases. The publisher capture was correctly skipped after the offline test gate failed.

The validator was corrected in commit `2132d64704a6c1b5ce0eaa7e7b73808d9c4e42f0` so the closed-schema key set and exact row-to-digest binding use the same Clang-header source-subtree comparator. The publisher workflow was also hardened to establish its deterministic report path before running tests; if an earlier gate fails before report creation, the always-run validation step records that fact without a secondary argparse failure, and artifact upload warns rather than masking the primary failure.

A new regression was added to pin the two distinct upstream license digests exactly and assert that the LLVM root license and Clang subproject license remain distinct. The suite target is now **39 publisher-capture tests + 14 eligibility tests = 53 integrated tests**.

The next commit binds this test and session-state update to one new exact HEAD. The acceptance run must require all 53 tests to pass; then it must run the updated metadata capture and inspect its fresh artifact, plus source eligibility, Stage 7A/cross-artifact, and PE32+ DLL/export workflows on that same exact HEAD. The previous 52-test failure remains historical and is not represented as a pass.


## 2026-12-04 — P2.2 publisher source/activity reconciliation — latest authoritative checkpoint

**Qualified evidence head:** `c7f80358fe80b5e75f99a7be167718858e15d029` on `audit/h4-e36-2-decoder-contract`.

- Updated `Docs/H4.0-E.3.6.5.1-Alternative-Oracle-Candidate-Audit.json` with metadata-only SHA-256 and byte-count pins from the exact-head P2.1 capture. ISA LICENSE/NOTICE/manifest, x86-64.net insn-NOTICE and site-served upstream LICENSE copies, and the pinned BinPrey dataset card are now identity-captured. Captured hashes are explicitly `CAPTURED_SHA256`, not rights-cleared `VERIFIED`.
- Corrected x86-64.net source mapping is confirmed: site `llvm-LICENSE.txt` response is byte-identical to pinned Clang `clang/LICENSE.TXT` (15,140 bytes; SHA-256 `ebcd9bbf783a73d05c53ba4d586b8d5813dcdf3bbec50265860ccc885e606f47`), not LLVM root `LICENSE.TXT`.
- BinPrey pinned dataset card is 8,088 bytes, SHA-256 `1fa869fc3dd8e498efc8ac560d866959e9c69b1bb544ae1d5b65312d48bed632`; pinned-revision dataset LICENSE and NOTICE endpoints returned HTTP 404. Contributor rights and data-file provenance remain unverified.
- Added regression `test_publisher_metadata_hashes_do_not_clear_rights_or_authorize_payload_use`; combined Windows suite now passes **54/54** on the qualified head.
- Publisher capture workflow now executes `Tools/E3_6_5_1/source_eligibility.py --audit ...` on the exact Windows checkout before any metadata capture.

**Exact-head Windows qualification on `c7f80358fe80b5e75f99a7be167718858e15d029`:**
- Publisher metadata + eligibility CLI: run `47234908284`, job `144711315281`, SUCCESS. 54 tests; audit CLI `AUDIT STRUCTURE PASS`; 6 sources; normative allowlist 0; 9/9 required metadata endpoints and content checks PASS; report structural validation PASS. Artifact `15788006795`, 2,987 bytes, ZIP SHA-256 `55dd8ce8194380473a8dad081e15aead838ea074e8ab7c92dace5ffa4e5cba24`.
- Downloaded artifact verification: embedded report 11,335 bytes, SHA-256 `0588b34367bb60241aa1790678b08591afa6d5a278962ffb4ec60e86a3f440bc`; report capture_commit matches `c7f80358fe80b5e75f99a7be167718858e15d029`; timestamp `2026-12-04T00:17:05+00:00`. Evaluation states all required metadata captured/content passed, B.1 `PARTIAL_BLOCKED`, B.2 `BLOCKED_NO_DATA_FETCH_OR_HASH_ATTEMPTED`, no dataset payload requested/retained/parsed, and corpus `0 / NOT_FROZEN`.
- Stage 7A/cross-artifact: run `47234908255`, job `144711314838`, SUCCESS. R2.6 170; R2.7.1–R2.7.10 158; Stage 7A 23/23; exact run-bound evidence binding covers 124 files. Artifact `15788532694`, 12,194 bytes, ZIP SHA-256 `6abca3791eaab0432df12d3029cdf27bbdd567124f5abbd00c448b85c6068254`.
- PE32+ DLL/export remains last qualified on P2.1 implementation head `d9e4ce0b7dd8b6778fc68e045185b72dd59daa08`, run `47232934948`, job `144704467103`: exports 26/26; native host/span 33/33; String pointer/length ABI 11/11. P2.2 changed only audit/tests/docs/workflow, not native DLL/compiler implementation; it was not rerun on `c7f80358fe80b5e75f99a7be167718858e15d029` and must not be described as exact-head `c7f80358fe80b5e75f99a7be167718858e15d029` qualification.

**Remaining gate:** B.1 substantive rights/provenance/activity adjudication is still PARTIAL_BLOCKED. ISA NOTICE-to-retained-field mapping and independent scope review remain pending; ISA `x86.json` digest is publisher-declared only; x86-64.net `insn.json` was not requested and AMD PPR-derived CPU fields stay excluded; BinPrey contributor rights and per-Parquet/generator lineage remain unverified. Activity decisions remain unchanged. No candidate dataset payload was requested, parsed, retained or ingested.

**Next engineering sequence:** (1) obtain authoritative BinPrey contributor/data-file rights and exact per-subset provenance; (2) perform exact-hash-bound human review of ISA NOTICE and third-party retained fields; (3) complete the x86-64.net field/source/attribution allow-deny map while excluding AMD PPR-derived fields; (4) obtain independent per-source, per-activity adjudication for all nine activities; (5) update eligibility only with source-backed accepted evidence, then separately reconsider B.2. B.2 stays blocked until B.1 closes.

Issue #138 is OPEN and contains the P2.2 evidence and residual blockers. PR #128 remains OPEN / DRAFT / UNMERGED. Default branch `Sharnou-Compiler` was not updated. Normative allowlist is 0; corpus is 0 / NOT_FROZEN; Decoder A/B are NOT IMPLEMENTED; DPRB against actual decoder exports is NOT RUN; overall Reverse Engineering remains INCOMPLETE.


## 2026-12-04 — P2.2 source-eligibility regression precision refinement

The source eligibility regression was refined to reflect the current evidence state accurately: the license/notice metadata bytes may be captured, but their digest status remains `CAPTURED_SHA256`, not rights-cleared `VERIFIED`. The test name now identifies unverified metadata as the blocking condition rather than claiming that all metadata hashes are missing.

The fail-closed regression also binds the expected exact ISA Database LICENSE/NOTICE/manifest hashes, x86-64.net `insn-NOTICE.txt` hash, and BinPrey pinned card hash. This prevents a wrong metadata response from silently replacing the recorded identities while preserving the rule that metadata hashing alone does not authorize retention, parsing, CI, redistribution or commercial use.

The resulting commit requires exact-head Windows execution of the combined publisher/eligibility suite, the committed eligibility CLI, Stage 7A/cross-artifact checks and the PE32+ DLL/export regression. The source rights/provenance disposition remains unchanged: B.1 PARTIAL_BLOCKED, B.2 blocked, normative corpus 0 / NOT_FROZEN.


## 2026-12-04 — P2.2 final metadata recapture and evidence-binding checkpoint

**Source audit evidence head:** `f591a74f9ff0653e2d7f9a815400f3524e97dfc3`. This commit updated the machine-readable candidate audit to record the immediately preceding 54-test P2.2 capture and preserved the prior d9e4 capture as historical evidence.

A further publisher/eligibility qualification was run on this exact audit head:
- Workflow: E3.6.5.1 Publisher License and Notice Pin Capture.
- Run: `47235712238`, job `144714145044` — SUCCESS.
- Combined publisher/eligibility tests: **54/54 PASS**.
- Committed source-eligibility CLI: `AUDIT STRUCTURE PASS`; 6 sources; normative allowlist 0.
- Required metadata endpoints: 9/9 HTTP 200; content checks PASS; detached report structural validation PASS.
- Metadata total: 105,260 bytes.
- Report: 11,335 bytes, SHA-256 `f5fc073250a2d5c003cfc81e99418268055f17b3d2581b73daf88a6e6fbc502d`; its `capture_commit` equals `f591a74f9ff0653e2d7f9a815400f3524e97dfc3`; capture timestamp `2026-12-04T00:22:54+00:00`.
- Artifact `15788723616`: 2,988 bytes; ZIP SHA-256 `008dce0ef926dad5ab7360de5fadbf156ffa9406835e0049f718549f340b31dd`.
- Report state: B.1 `PARTIAL_BLOCKED`; B.2 `BLOCKED_NO_DATA_FETCH_OR_HASH_ATTEMPTED`; no candidate payload requests, retention or parsing; corpus `0 / NOT_FROZEN`.

The capture response bodies remain discarded by design. The identity hashes do not establish activity rights, a contributor chain, or per-field provenance. BinPrey LICENSE/NOTICE remain 404 at the pinned revision; the ISA x86.json digest is publisher-declared only; x86-64.net insn.json was not requested and AMD PPR-derived fields remain excluded.

**Compiler/native regression evidence on parent source/test head** `70c47408abc7e63d8f926e1e1aa480773e2471c1` (the following `f591a74` commit changed only this audit JSON):
- Stage 7A run `47235432698`, job `144713161110`: R2.6 170, R2.7.1–R2.7.10 158, Stage 7A 23/23, evidence binding 124 files; SUCCESS. Artifact `15787672838`, 12,191 bytes, ZIP SHA-256 `650f0fe952cbc691a0ed9abaf1c3ccff68f79018fc45250130448462646dce38`.
- PE32+ DLL/export run `47235432697`, job `144713161183`: PE exports 26/26, native host/span 33/33, String pointer/length ABI 11/11, native Stage 7A 23/23; SUCCESS. Artifact `15789096735`, 4,387 bytes, ZIP SHA-256 `efb55a6debd3082a0a81b8697ca4d9d965ecbd5d43be01ecbc7217ccae138dd8`.

The native/compiler results are exact for `70c474`; they are not falsely relabeled as runs on `f591a74`. The P2.2 audit-head capture was separately requalified on `f591a74`. Overall RE remains INCOMPLETE; normative allowlist 0 / corpus NOT_FROZEN; Decoder A/B NOT IMPLEMENTED; DPRB actual exports NOT RUN. PR #128 remains OPEN / DRAFT / UNMERGED, default branch unchanged.


## Reverse Engineering P2.3 implementation checkpoint — 2026-12-04

- Starting branch `audit/h4-e36-2-decoder-contract`, HEAD `0678a670591526e24a7fde7db3471f14a69c97ca`; PR #128 remains OPEN / DRAFT / UNMERGED.
- Added a machine-readable source/field/activity matrix with nine scopes covering all six source boundaries.
- Added a fail-closed Python validator and adversarial tests for digest semantics, duplicate/unknown scopes, closed activity shape, source-level decision ceilings, AMD PPR/APM hard exclusions, reviewer independence and exact-scope binding.
- Wired source eligibility and metadata-only publisher-capture Windows workflows to run the new validator.
- No source activity is promoted to ELIGIBLE; no independent reviewer, permission or content review is invented.
- No candidate payload was fetched, parsed, retained or hashed. B.2 remains blocked; corpus 0 / NOT_FROZEN; Decoder A/B unauthorized; DPRB not run.
- Windows qualification is pending; this entry makes no test-success claim before the exact-head runs are inspected.


## P2.2 evidence-register reconciliation — 2026-12-04

- Corrected the audit's `latest_b1_metadata_capture` pointer to the latest successful metadata-only report: run 47235712238, exact capture head `f591a74f9ff0653e2d7f9a815400f3524e97dfc3`, 54/54 combined tests, 9/9 required endpoints and report SHA-256 `f5fc073250a2d5c003cfc81e99418268055f17b3d2581b73daf88a6e6fbc502d`.
- Preserved prior captures 47235426889 and 47232934950 in `metadata_capture_history`; this is a pointer reconciliation, not deletion or replacement of history.
- The newest report remains metadata-only: no candidate payload request, parsing, retention or corpus admission. B.1 substantive adjudication remains PARTIAL_BLOCKED; B.2 remains blocked.
- The P2.3 implementation commit is `b8e5cba21671d9b2e5fbd3dca20dfdc01cf222be`. Exact-head Windows validation for this new code remains unobserved.


## P2.3.1 qualification readiness — 2026-12-04

- Hardened `source_activity_scope.py` to reject malformed non-string and unhashable values in activity sets, source IDs, scope types, target identity statuses, evidence digest statuses, and source activity maps without relying on Python set membership on untrusted values.
- Added adversarial test method `test_unhashable_and_malformed_json_values_fail_closed_without_exception`, expanding the P2.3 activity-scope suite to 17 test methods.
- Latest code/test HEAD: `e99a5d446ed7aacf8db35ba92eb4fd697b4104ae`.
- GitHub Actions workflow definitions are active and contain the required matrix-validator invocation. However, querying Actions runs for the latest head and the branch history shows no Windows run for `e99a5d4` or its P2.3 parent. Commit status is `pending` with zero status checks. Therefore exact-head Windows qualification remains **NOT RUN / NOT QUALIFIED**.
- The repository connector available in this session exposes read access to Actions runs and logs but no workflow-dispatch operation. No run was fabricated and no previous-head result is substituted for this commit.
- Next qualification step: invoke both existing workflows from GitHub Actions for branch `audit/h4-e36-2-decoder-contract` at exact HEAD `e99a5d446ed7aacf8db35ba92eb4fd697b4104ae`, then inspect full job logs and bind the run IDs/artifacts to that commit.
- B.1 remains PARTIAL_BLOCKED; B.2 remains blocked; normative allowlist and corpus remain zero; Decoder A/B are unauthorized and unimplemented; DPRB remains not run.


## E.3.6.5–E.3.6.11 implementation blueprint generated — 2026-12-04

### Work performed
- Re-read the required current-branch AI preflight, session state, master development plan, issue register, README, the live E.3.6.5–E.3.6.12 roadmap, source/activity and candidate audit records, decoder architecture, vector contract, independent derivation contract, physical-read protocol, native ABI qualification document, relevant GitHub issues and PR #128.
- Inspected branch `audit/h4-e36-2-decoder-contract` at starting HEAD `654e5ff2922bd18083ab84bf30c30cc24f496fba`. PR #128 was OPEN / DRAFT / UNMERGED.
- Added `Docs/H4.0-E.3.6.5-to-E.3.6.11-Implementation-Blueprint.md`, expanding all seven milestones into dependency gates, source/right boundaries, catalog schemas, derivation requirements, independent decoder architectures, physical-read matrices, fuzzing and PE integration requirements.
- Created issue #141 (E.3.6.6), #142 (E.3.6.7), #143 (E.3.6.8), #144 (E.3.6.9), #145 (E.3.6.10) and #146 (E.3.6.11). Updated #133 and #134 with blueprint references.
- Updated this state record, the master plan, issue register, README navigation and canonical E.3.6.5–E.3.6.12 roadmap to link the new implementation blueprint.

### Evidence classification
- **REPOSITORY PRESENT / STATIC REVIEWED:** blueprint, milestone issue definitions and documentation links.
- **NOT RUN:** no native decoder implementation, source payload processing, normative corpus construction, Windows build/test, hardware watchpoint calibration, DPRB or fuzz/PE integration execution was performed in this session.
- Documentation/issue creation is not source-rights adjudication or milestone qualification.

### Live milestone status (not promoted)
| Milestone | Status |
|---|---|
| E.3.6.5 source eligibility | PARTIAL / BLOCKED; issue #133 and candidate audit #134–#140 remain active |
| E.3.6.6 catalog/applicability | NOT CLOSED; issue #141 |
| E.3.6.7 normative corpus | 0 / NOT_FROZEN; issue #142 |
| E.3.6.8 Decoder A | NOT IMPLEMENTED; issue #143 |
| E.3.6.9 Decoder B | NOT IMPLEMENTED; issue #144 |
| E.3.6.10 DPRB on actual exports | NOT RUN; issue #145 |
| E.3.6.11 differential/fuzz/PE integration | NOT COMPLETE; issue #146 |

Intel SDM-derived automated processing/derived corpus use and AMD APM/PPR-derived reverse engineering remain excluded for the current release unless exact activity-specific permission is independently established. Do not obtain excluded source payloads or promote secondary/hardware observations into normative truth. The catalog may only claim a narrow source-backed profile. Decoder A/B remain gated on immutable corpus freeze.

PR #128 remains OPEN / DRAFT / UNMERGED. The self-hosted DevAgent GitHub-auth milestone remains deferred until E.3.6.5–E.3.6.11 and the associated release gate are genuinely complete.


## E.3.6.5 current-release normative boundary implemented and Windows-qualified — 2026-12-04

### Decision
The current-release source eligibility decision is **CLOSED BY EXCLUSION**, not by legal clearance. The decision records 13 source/candidate classes across all nine required activities. No normative source is admitted; no instruction form/vector is claimed as normatively supported. Intel SDM and AMD APM/PPR derived inputs remain excluded from current-release normative/automated corpus processing absent exact permission and independent review. Alternative datasets and formal models remain limited secondary references or observations, not normative authorities.

Canonical files:
- `Docs/H4.0-E.3.6.5-Current-Release-Source-Boundary.md`
- `Docs/H4.0-E.3.6.5-Current-Release-Source-Boundary.json`
- `Tools/E3_6_5_1/source_boundary.py`
- `Tests/E3_6_5_1/test_source_boundary.py`

### Exact-head Windows evidence
Tested code/test/workflow head: `9df588f4a43d478e683afac9fdb995cf4be98b95`.
- Run [47309662054](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47309662054), job `144961491422`: SUCCESS; 88/88 tests on Windows Server 2025. Source eligibility audit structure PASS, activity-scope matrix PASS, current-release boundary PASS, existing audit/matrix reconciliation PASS. Thirteen source classes; normative allowlist 0; normative vectors 0; corpus NOT_FROZEN. Legal conclusion NONE; independent substantive review NOT_RECORDED.
- Run [47309661987](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47309661987), job `144961513033`: SUCCESS; metadata-only capture 11 records / 105,260 bytes. Data payload retrieval/parsing/retention NOT PERFORMED. BinPrey dataset LICENSE and NOTICE endpoints HTTP 404. Artifact 15828876433, 2,986 bytes, SHA-256 `187fe79b75ed5f0d196c02f7752a7d8d4b8e231222f0622c0f82377695935745`.
- Run [47309661959](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47309661959), job `144961457942`: SUCCESS; R2.6 170, R2.7.1–R2.7.10 158, Stage 7A 23/23, evidence binding 124 inputs.

A previous integration run failed because the new validator call omitted its required existing-audit and activity-matrix arguments; the workflow was corrected and the latest exact-head run above passed. Preserve the failed attempt in Actions history.

### Status and next action
- Current-release E.3.6.5 boundary: CLOSED BY EXCLUSION.
- Broader positive rights/provenance adjudication: OPEN / NOT LEGALLY ADJUDICATED; issues #133/#134 stay open.
- E.3.6.6: may proceed source-neutral schemas/taxonomy/coverage accounting only; all forms UNKNOWN_SOURCE or OUT_OF_SCOPE until a normative source is admitted.
- E.3.6.7: BLOCKED_NO_NORMATIVE_AUTHORITY; corpus 0/NOT_FROZEN.
- E.3.6.8/9: Decoder A/B NOT AUTHORIZED / NOT IMPLEMENTED.
- E.3.6.10: DPRB against actual decoder exports NOT RUN.
- E.3.6.11: differential/fuzz/PE integration NOT COMPLETE.

No candidate dataset or excluded vendor payload was acquired. PR #128 remains OPEN / DRAFT / UNMERGED. SHARNOU-DEVAGENT-SELFHOST-GITHUB-AUTH-01 remains deferred until the remaining reverse-engineering gates are genuinely complete.


## E.3.6.6 source-neutral AMD64 catalog scaffolding — exact-head Windows qualification — 2026-12-04

### Implementation

Repository: `Sharnou/Sharnou-Compiler`  
Branch: `audit/h4-e36-2-decoder-contract`  
Final code/test/workflow qualification HEAD: `3e05506d2029a68d638180d3cc6d96602d187833`  
PR #128 remains OPEN / DRAFT / UNMERGED.

Added:
- `Schemas/E3.6.6/amd64-instruction-form.schema.json`
- `Schemas/E3.6.6/amd64-processor-profile.schema.json`
- `Docs/H4.0-E.3.6.6-Coverage-Taxonomy.json`
- `Docs/H4.0-E.3.6.6-AMD64-Coverage-Catalog.json`
- `Docs/H4.0-E.3.6.6-Processor-Applicability.json`
- `Docs/H4.0-E.3.6.6-Excluded-and-Unknown-Coverage.csv`
- `Docs/H4.0-E.3.6.6-AMD64-Catalog-and-Applicability.md`
- `Tools/E3_6_6/catalog_contract.py`
- `Tests/E3_6_6/test_catalog_contract.py`, `Tests/E3_6_6/run_tests.py`
- `.github/workflows/e3-6-6-catalog-contract.yml`

The inventory contains 25 accounting dimensions: 24 UNKNOWN_SOURCE and one OUT_OF_SCOPE for AMD PPR-derived third-party processor/feature fields. It contains zero instruction forms, zero supported forms, zero processor profiles, zero feature interpretations, zero OS-state observation records and zero errata applicability records. Candidate profile remains UNSELECTED. CPUID/OS-state raw values are observation-only. No source-derived instruction semantics, vendor applicability, stepping or errata conclusions were invented.

### Exact-head Windows evidence

- E.3.6.6 combined gate [run 47314856506](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47314856506), job `144979168110`: SUCCESS on exact HEAD above, Windows Server 2025, Python 3.12.10. E.3.6.5 source audit/activity/boundary dependency steps all PASS. Combined tests: **117/117**, 0 failures, 0 errors, 0 skips. Source-neutral validator errors: 0. Qualification status: `WINDOWS_CI_PASS_SOURCE_NEUTRAL_SCAFFOLDING_ONLY`.
- Evidence artifact [15829972566](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47314856506/artifacts/15829972566): 1,832 bytes; ZIP SHA-256 `4aea93c2f02384683709bed6ea31148f5a6bdc42b6ba234fcc53c94e090a78d6`.
- Same exact HEAD compiler/cross-artifact run [47314856493](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47314856493), job `144979168382`: SUCCESS. R2.6 170/170; R2.7.1–R2.7.10 158/158; native Stage 7A 23/23; source encoding 166 repository files; exact R2.7.10 evidence binding 124 tracked inputs. Evidence artifact [15829299135](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47314856493/artifacts/15829299135): 12,205 bytes; ZIP SHA-256 `699d336a1c9b0736470c0585e310b0c945cb8b2f5cb5a5d3a9b2bf9629cab0b2`.

### Preserved qualification failures and repairs

- Initial E.3.6.6 run [47314507320](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47314507320), implementation HEAD `2fd8740f40200c6f72a9cdf56acbeee806454de6`: FAILED. Windows checkout line endings caused raw Git-blob identity and CSV projection mismatches; Python `-I` isolated-mode discovery also failed to expose the repository-root `Tools` namespace.
- Second run [47314714791](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47314714791), HEAD `cfddf60eebf97fb97ccb67ea0d5a5f93a6cd1e47`: 117 tests, 116 passed and one failed because the CRLF regression test fixture was double-escaped. The source-neutral repository validator itself reported zero validation errors.
- Repairs: normalize Windows CRLF to canonical LF before Git-blob identity and CSV comparison; add the repository root explicitly to the isolated test runner's import path; correct the CRLF test literal. Final exact-head gate then passed 117/117.

### Status

- E.3.6.6 source-neutral scaffolding: WINDOWS CI PASS.
- Full declared AMD64 profile/catalog and source-backed applicability closure: PARTIAL_BLOCKED / BLOCKED_NO_NORMATIVE_AUTHORITY.
- Coverage inventory: 25 cells; 24 UNKNOWN_SOURCE / 1 OUT_OF_SCOPE.
- Instruction forms/support: 0 / 0; processor applicability records: 0.
- Normative corpus: 0 / NOT_FROZEN; E.3.6.7 BLOCKED_NO_NORMATIVE_AUTHORITY.
- Decoder A/B: NOT AUTHORIZED / NOT IMPLEMENTED.
- DPRB against actual decoder exports: NOT RUN.
- E.3.6.11 differential/fuzz/PE integration: NOT COMPLETE.
- No vendor payload acquisition, decoding, normative vector generation, corpus freeze or hardware CPUID probing performed.

Issue #141 remains OPEN because the normative source/profile closure requirement is not met. Issue #142 remains OPEN / BLOCKED. No milestone or reverse-engineering system completion is claimed.


## E.3.6.7 corpus release dependency gate — exact-head Windows qualification — 2026-12-04

- Starting branch HEAD: `8de230db5537c68086e018f466bfa29db3c8c205`.
- Final code/test/workflow qualification HEAD: `c712119d6f899493947fcb21bc3cf995ac6000fc`; subsequent documentation-only status commit recorded below.
- Added source-neutral readiness schema/report, nine blocked gates, 25-cell catalog-to-corpus ledger (24 BLOCKED_UNKNOWN_SOURCE / 1 EXCLUDED), explicit unassessed discrepancy ledger, validator, regression runner and Windows workflow.
- Pins and reconciles current E.3.6.5 decision, E.3.6.6 catalog/processor/taxonomy, E.3.6.3-B vector schema, E.3.6.3-C derivation validator and canonical corpus manifest. The existing E.3.6.3-C release predicate is reused; no derivation algorithm was replaced.
- The canonical empty manifest includes a documented human-readable `note` field not consumed by the older E.3.6.3-C closed predicate. The adapter validates that exact note value and removes only this metadata field from the in-memory projection passed to C. It does not mutate the persisted manifest or weaken any release criterion.
- E.3.6.7 run [47317104655](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47317104655), job `144986833035`: **SUCCESS** on exact code/test/workflow HEAD above, Windows Server 2025 / Python 3.12.10. Combined E.3.6.5, E.3.6.6, E.3.6.3-B, E.3.6.3-C and E.3.6.7 tests: **192/192**, 0 failures, 0 errors, 0 skipped. Source eligibility/activity/boundary gates PASS; E.3.6.6 catalog validator PASS; readiness validator errors 0. Report label: `WINDOWS_CI_PASS_BLOCKED_RELEASE_ENFORCEMENT_ONLY`.
- E.3.6.7 evidence artifact [15830009570](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47317104655/artifacts/15830009570): 2,053 bytes; ZIP SHA-256 `6b4288b9c412c4362fae36a7a56a311cb7452ecc3d1b542c9370dd4577d6adbe`.
- Same exact code/test/workflow HEAD cross-artifact run [47317104627](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47317104627): SUCCESS; R2.6 170/170, R2.7.1–R2.7.10 158/158, Stage 7A 23/23, UTF-8/no-BOM 171 files, exact evidence binding 124 inputs. Artifact [15830478300](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47317104627/artifacts/15830478300): 12,200 bytes; ZIP SHA-256 `de5d37f27fb1f51c00581723d9840bcbf4f9977b40c46639c3cb3cdab0231bed`.
- Preserved initial E.3.6.7 run [47316919940](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47316919940): 190 tests with four failures, all due the canonical manifest's `note` metadata differing from the older C verifier's closed input shape. The exact-note, in-memory projection adapter and two regressions repaired this; final head passed 192/192.
- Current status: source-neutral blocked-release enforcement WINDOWS CI PASS. Actual normative corpus remains **0 / NOT_FROZEN**; source allowlist 0; instruction forms 0; selected profile none; independent derivations/reviews 0; discrepancy assessment NOT PERFORMED; freeze ineligible/not performed; Decoder A/B unauthorized; DPRB NOT RUN; E.3.6.11 NOT COMPLETE.
- No vendor or dataset payload was acquired/processed; no expected decode result, normative vector, independent derivation, third-party review, corpus digest or freeze record was created.

PR #128 remains OPEN / DRAFT / UNMERGED. Issue #142 remains OPEN / BLOCKED_NO_NORMATIVE_AUTHORITY. The gate is accepted as blocked-state enforcement only, not corpus release or reverse-engineering completion.


## E.3.6.5 normative-source authority re-entry audit — 2026-12-04

- Reviewed the live branch `audit/h4-e36-2-decoder-contract`; PR #128 at review time was OPEN / DRAFT / UNMERGED, head `3497070d99fcc47baf9abdc1ff1a76161e64678d`.
- Added `Docs/H4.0-E.3.6.5-Authority-Reentry-Evidence-Audit.md` with current official Intel and AMD source/terms evidence, candidate-source role separation, exact authority-instrument requirements, scope-specific Intel/AMD permission-request contents, and positive-admission acceptance criteria.
- Primary-source findings: Intel SDM landing page reports update 2026-10-09 and version 093; Intel Terms of Use §8.1 limits the standard document permission to informational/non-commercial personal use and requires express written permission for other uses, while the SDM notice's implementation sentence is not treated as blanket derived-corpus/publication permission. AMD APM Vol. 1 is Publication 24592 Rev. 3.24 (Aug 2025); its notice says no IP license is granted and restricts unauthorized use, while AMD site terms separately restrict commercial/public use and require prior written permission for copying/distribution.
- Secondary candidates remain non-normative: ISA Database publishes a CC0 claim but discloses model-assisted extraction from vendor specifications and third-party NOTICE content; x86-64.net identifies XED/Clang-derived data and AMD PPR-derived processor metadata; BinPrey is hardware-observation evidence with missing dataset LICENSE/NOTICE and incomplete contributor/Parquet lineage; XED remains a reference implementation only.
- **No positive source admission occurred.** The current-release source boundary remains CLOSED BY EXCLUSION; normative allowlist 0; E.3.6.6 forms 0; E.3.6.7 corpus 0 / NOT_FROZEN. No candidate payload was acquired, parsed, or retained. No legal conclusion or independent substantive review was invented.
- Reconciled the stale `Docs/H4.0-E.3.6.5.1-Next-Milestones.md` B.1.P.2 handoff: P2.2 metadata capture is already recorded on `f591a74f9ff0653e2d7f9a815400f3524e97dfc3` (Windows run 47235712238, 54/54, 9/9 required endpoints); activity-scope and source-boundary controls are exercised in the E.3.6.7 integrated exact-head Windows run 47317104655 (192/192) on code/test/workflow HEAD `c712119d6f899493947fcb21bc3cf995ac6000fc`. These runs qualify metadata identity and blocked-state enforcement only, not rights.
- Next external dependency: receive a rights-holder instrument that covers exact source revisions and all required activities, product/CPU scope, CI processing, expected-result publication, redistribution, commercial use and downstream distribution; then obtain independent qualified review bound to the instrument/source hashes. Until then, keep candidate payload acquisition, E.3.6.7 corpus generation, Decoder A/B, DPRB and E.3.6.11 blocked.
- This session changed documentation only; no compiler/runtime/decoder source, native executable, CI workflow definition, or default branch was changed. The documentation push automatically triggered Stage 7A/cross-artifact Windows run [47319934378](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47319934378) on exact HEAD `9e4334fab0359b0e1a4e1c28ffadc2a54ba52ed5`: SUCCESS; UTF-8/no-BOM 172 files; R2.6 170/170; R2.7.1–R2.7.10 158/158; Stage 7A 23/23; R2.7.10 evidence binding 124 tracked inputs. Artifact [15832429633](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47319934378/artifacts/15832429633): 12,202 bytes; SHA-256 `df7293a4a84f514a86060134959ffee490fa71b85af52c22b1db448cd9eecf54`. This qualifies the exact documentation-bearing branch and existing compiler regression scopes only, not source rights, normative corpus, decoders, or DPRB. PR #128 remains OPEN / DRAFT / UNMERGED.


## Latest session entry — 2026-12-04 — E.3.6.5-R1.1–R1.4 request preparation

**Starting branch HEAD for this work:** `98f97a5d65a9bc33c89872e5becb3109a206d037`  
**Resulting documentation commit before this state-file update:** `ff741d38ff4284b9a129d9acf0427e13eea50c99`  
**Branch:** `audit/h4-e36-2-decoder-contract`  
**PR #128:** OPEN / DRAFT / UNMERGED.

### Files prepared
- `Docs/H4.0-E.3.6.5-R1.1-Intel-SDM-Rev093-Permission-Request.md` — complete unsent request draft for Intel SDM Version 093, four logical volumes and applicable Documentation Changes; nine activities, CI, public derived-vector publication, commercial and downstream customer distribution are separately addressed.
- `Docs/H4.0-E.3.6.5-R1.2-AMD-APM-Permission-Request.md` — AMD source schedule covers combined Publication 40332 Rev. 4.09; Vol. 1 Publication 24592 Rev. 3.24; Vol. 2 Publication 24593 Rev. 3.46; Vol. 3 Publication 24594 Rev. 3.39; Vol. 4 Publication 26568 Rev. 3.26; and Vol. 5 Publication 26569 Rev. 3.16. Volume 5 remains NDA-excluded. Exact PPR inventory remains unresolved. All nine activities and AMD-only versus cross-vendor scope are separately requested.
- `Docs/H4.0-E.3.6.5-R1.3-R1.4-Contact-Routing-and-Chain-of-Custody.md` — contact route findings, applicant identity gate, private chain-of-custody data model, and response-handling controls.
- `Docs/H4.0-E.3.6.5-Authority-Reentry-Next-Milestones.md` — updated R1 status and links.
- `README.md` — added discoverability links to the request package.

### External verification performed
- Intel official SDM landing page identifies Version 093 and says the combined/four-volume/ten-volume SDM packages contain identical content; the page reports update date 2026-10-09.
- Intel Website Terms §6.4 identifies `copyrightagent@intel.com` for requests outside editorial/educational use. §8.1 states the standard document permission is informational/non-commercial personal use and other use requires express written permission. The terms page reports last modified 2024-06-21; it must be rechecked at submission.
- AMD official document pages identify Vol. 2 Rev. 3.46 and Vol. 3 Rev. 3.39, both released 2026-10-28. AMD combined Publication 40332 Rev. 4.09 is recorded as March 2026. Vol. 1 Rev. 3.24 and Vol. 4 Rev. 3.26 remain the last recorded official revisions; any later revision claims require direct AMD verification. Vol. 5 Rev. 3.16 carries AMD Confidential — Distribution with NDA.
- AMD official Terms require prior written permission for publication/distribution and restrict commercial/public use. AMD's public contact directory does not expose a dedicated external IP-permission inbox. The public DMCA address is a takedown/counter-notice route, not a license request channel. The Media Library trademark contact is not assumed to cover APM/PPR permissions.

### Exact execution status
- R1.1 Intel package: DRAFT PREPARED; applicant details and submission authority missing; NOT SENT.
- R1.2 AMD package: DRAFT PREPARED; PPR inventory and exact current revisions for all relevant publications need AMD confirmation; NOT SENT.
- R1.3 Intel route: VERIFIED.
- R1.3 AMD direct IP-permission route: BLOCKED pending AMD routing confirmation.
- R1.4 chain-of-custody: TEMPLATE PREPARED; no sent message, receipt or case number exists.
- Overall R1: `PREPARED_WITH_APPLICANT_IDENTITY_AND_AMD_ROUTING_BLOCKERS`.

### Tests and evidence
This was documentation and web-source verification only. No compiler source, native implementation, decoder, tests, or CI workflow was modified. No local tests were run. Windows workflow run `47324582306` (Stage 7A) was observed IN_PROGRESS on the documentation-bearing predecessor/current request-package head during this session; no pass is claimed here. Exact-head recheck is required after final status-file commit.

### Boundaries preserved
No permission request was sent; no applicant identity or signatory was fabricated; no legal conclusion or independent reviewer acceptance was claimed; no source payload was acquired; AMD Volume 5 and third-party AMD PPR-derived fields remain excluded. The normative allowlist remains 0 and E.3.6.7 remains 0 / NOT_FROZEN. Decoder A/B remain NOT AUTHORIZED, DPRB against actual exports NOT RUN, and E.3.6.11 NOT COMPLETE.


## Latest session entry — 2026-12-04 — GitHub source repository audit

**Starting HEAD:** `4134ce0f1b26b0a882621ec0b0b63f43bd9b4f1a`  
**Branch:** `audit/h4-e36-2-decoder-contract`  
**PR #128:** OPEN / DRAFT / UNMERGED.

### Intel `intel/SDM` inspected
- Official Intel GitHub organization repository; inspected main commit `35eface1b7ee003a1cda95005ec5fd83de658a64`, dated 2026-10-13.
- Tree metadata: 3,233 entries / 3,218 blobs; 741 instruction XML records, 741 instruction HTML pages, 749 definition pages, 102 category XML files, compressed index/definitions/intrinsics/performance data; no PDFs.
- Repository README and FAQ call it a preview, not the official architecture description. Release notes say Version 92 (June 2026) and near-complete Volume 2 ch. 3–6 coverage. FAQ/announcement say the specification is incomplete, has untested areas and is not yet sufficiently validated for reliance; major feature omissions are documented.
- Its notice grants no general IP license except unmodified copy and specifically identified 0BSD sample code; a software-implementation clause is limited to Intel referenced products, and the notice grants no document-derivative rights. Repo description says data combines SDM and XED.
- Current official Intel SDM listing identifies Version 093, updated 2026-10-09. Thus the GitHub preview is not a current or complete substitute for SDM Version 093 and is not admitted as normative.

### AMD GitHub search
- `amd/amd_energy`: AMD-owned narrow RAPL energy-monitoring driver; README references PPR candidates 55570, 56176 and 55898 for selected Family 17h/19h models, not a complete AMD64 source collection. The 56176 README model label and URL conflict (31h vs 71h), unresolved.
- `AMDESE/bmc-ppr`: BMC Post Package Repair for DIMMs, not CPU PPR documentation.
- `AMDESE/rasdaemon`: RAS/MCE software and AMD SMCA handling code, not a primary architecture source.
- Official AMD portal identity leads cross-checked for PPRs 57238 (Family 1Ah Models 00h–0Fh C1_0.49 PUB, 2026-03-13), 57883 (Family 1Ah Model 11h B0 PUB, 2024-10-11), and 57930 (Family 1Ah Model 70h A0 PUB, 2025-06-27). These are processor-specific and non-exhaustive; AMD must confirm exact applicability and rights.
- Other code repositories surfaced manual references but are discovery indexes only. No third-party manual mirror was used.

### Files committed
- `Docs/H4.0-E.3.6.5.5-GitHub-Source-Repository-Audit.md` — detailed audit, source classification and implications.
- `Docs/H4.0-E.3.6.5-R1.1-Intel-SDM-Rev093-Permission-Request.md` — conditional section clarifies that `intel/SDM` preview data is not part of the Version 093 request; use would require a separate exact-commit/XED-lineage addendum.
- `Docs/H4.0-E.3.6.5-R1.2-AMD-APM-Permission-Request.md` — added the PPR identity leads and the 56176 model-name discrepancy.
- `Docs/H4.0-E.3.6.5-Authority-Reentry-Next-Milestones.md` and `README.md` — linked and summarized the audit.

### Inspection and safety boundary
Only repository metadata, tree path/size counts, README/FAQ/release-note/license notice text and selected public AMD document identity pages were inspected. No Intel instruction XML, compressed JSON/XML payload, AMD PPR ZIP, manual PDF or third-party mirror content was fetched, retained, parsed or ingested. No expected-result vectors, derivations, decoder implementation or independent review were created.

### Exact status
This work is discovery-only. Current-release source boundary remains CLOSED BY EXCLUSION; positive admission remains BLOCKED_PENDING_AUTHORITY_AND_INDEPENDENT_REVIEW; E.3.6.6 remains BLOCKED; E.3.6.7 remains 0 / NOT_FROZEN; Decoder A/B NOT AUTHORIZED; DPRB NOT RUN; E.3.6.11 NOT COMPLETE. Candidate payload acquisition remains disabled. No legal conclusion or permission is claimed.

### Qualification
The two existing Windows workflows passed on the starting documentation head `4134ce0f1b26b0a882621ec0b0b63f43bd9b4f1a`: Stage 7A run `47324819733` and DLL Export Profile run `47324819701`. Those results predate the source-audit documentation commits and do not qualify the new final documentation head. Exact-head Windows workflow recheck is required after this session's final commit.


### Repository persistence / final-session checkpoint — 2026-12-04

- GitHub source audit report created: `Docs/H4.0-E.3.6.5.5-GitHub-Source-Repository-Audit.md` (commit `3b586fa6fac93730e6656718cb12cb5d4508c564`).
- Intel request updated to state that `intel/SDM` preview data is outside the Version 093 request and requires a separate exact-commit/XED-lineage addendum if selected (commit `94dd41a84d47895573abd3f8fe8930a8a61703e8`).
- AMD request updated with the PPR discovery leads and the unresolved Publication 56176 Model 31h/71h identity conflict (commit `c4d15364b03ddade504c97a1ce76c4d038867ca7`).
- Authority-reentry plan and README linked the new audit; issue register updated (commits `473364983a2af8701860976b920f78cc1950f3f0`, `f9fca1cf1fbab57a549d9064d8d0e8d8ffae2069`, `15d9e5e5dfdd8bce55036756b4d6753b0a960c4e`).
- GitHub issue #8 body updated; source-research findings posted to #133, #134 and #8.
- The exact source-research boundary remains metadata/readme/notice/tree-only. No instruction XML, compressed data payload, PPR archive, PDF, or third-party mirror was acquired or ingested.
- Windows exact-head workflows were started on predecessor documentation head `15d9e5e5dfdd8bce55036756b4d6753b0a960c4e`: Stage 7A run `47328449235` and DLL Export Profile run `47328449181` were IN_PROGRESS at the last check. They are not passes for the subsequent session-state commit; final-head qualification must be checked independently.


## Latest session entry — 2026-12-04 — AMD / ROCm GitHub no-contact source pivot

**Starting HEAD:** `6b5f10622ff4382a8b8334e0d1191afc948e10d6`  
**Branch:** `audit/h4-e36-2-decoder-contract`  
**User directive:** Do not ask Intel or AMD for permission; do not contact either vendor.  
**PR #128:** OPEN / DRAFT / UNMERGED.

### Repositories examined and findings
- `amd/OPTIMA-Architecture`: enterprise data-intelligence/lakehouse reference architecture (MinIO/Iceberg/Nessie/Dremio/Trino/Dagster/Superset/PuppyGraph/LLM bot), MIT for AMD IT-authored content. Not CPU architecture, AMD64 ISA, APM/PPR or decoder data.
- `amd/aocl-utils`: main commit `059f9a41719c6586507ad6f0bd9095565a1bbbf1`, dated 2026-11-11, AOCL-Utils 6.0.0. Contains AMD CPUID API/implementation for vendor, family, model, stepping, Zen microarchitecture, feature flags, usable ISA, x86-64 levels, cache/topology and hybrid-core detection. Repository license is file-by-file (BSD-3-Clause, MIT, NCSA); inspected CPUID implementation/header files carry BSD-3-Clause. Use only individually verified files, preserve notices and non-endorsement terms. The 255 `simnowdata` mock profile files do not show individual license/provenance information in the inspected records and remain quarantined / NOT ADMITTED.
- `amd/Linux_ISP_Kernel`: commit `5b316a3d3ba4f799cb333c823b87f0793ea139a2` (2024-05-30); Linux kernel tree with x86 CPUID CSV and AMD CPU/IBS/MCE/SMCA handling. Root COPYING is GPL-2.0 WITH Linux-syscall-note. Implementation reference only; no direct inclusion into Sharnou code.
- `amd/amd_energy`, `amd/amd_hsmp`, `amd/apml_modules`: narrow GPL-2.0 energy/MSR/system-management drivers that point to family-specific PPR documentation but do not contain a complete AMD64 manual.
- `amd/esmi_ib_library`: E-SMI telemetry / platform-management library under NCSA; not instruction semantics.
- `amd/embedded-x86-ai`: BSD-3-Clause workshops and Ryzen AI/ROCm demos for embedded x86 platforms; not an AMD64 instruction specification, and certain compiled uses invoke a separate Ryzen AI EULA.
- `ROCm/amdgpu-isa-spec`: docs for AMDGPU instruction syntax, including GFX950 opcode/operand/assembly specifications; LICENSE Apache-2.0 with LLVM Exceptions. GPU ISA only; separate from AMD64 CPU work.
- `ROCm/llvm-project`: AMD LLVM fork under Apache-2.0 with LLVM Exceptions; useful compiler implementation reference, especially AMDGPU additions; not AMD64 normative architecture source.
- `ROCm/rocm-systems`: GPU profiler/emulation/system repository with CDNA/RDNA ISA models; multi-component licenses; GPU domain only.

### Durable files updated
- `Docs/H4.0-E.3.6.5.6-AMD-ROCm-GitHub-Only-Source-Pivot.md`: detailed source audit, no-contact decision, per-file license policy and next milestones.
- `Docs/H4.0-E.3.6.5-Authority-Reentry-Next-Milestones.md`: R1 vendor request path superseded and NC.1–NC.5/GFX-NC.1 introduced.
- R1.1 Intel, R1.2 AMD and R1.3/R1.4 route documents marked SUPERSEDED / DO NOT SEND.
- `README.md` now identifies the active no-contact GitHub-only source path.

### Technical boundaries
- No Intel/AMD request was sent; no vendor contact has occurred.
- No AMD PPR/manual payload was downloaded or processed.
- No AOCL SimNow mock profile was ingested; its per-file license and source provenance remain unresolved.
- No decoder vectors, normative forms, source-backed catalog, independent derivations, DPRB, or E.3.6.11 integration were generated.
- AMDGPU/GFX ISA and AMD64/x86 CPU ISA remain separate namespaces and must not be conflated.

### Current engineering gate state
- E.3.6.5 current-release boundary: CLOSED BY EXCLUSION.
- Positive normative source admission: BLOCKED (no approved normative source is admitted).
- E.3.6.6: BLOCKED.
- E.3.6.7: 0 / NOT_FROZEN.
- Decoder A/B: NOT AUTHORIZED under the existing normative milestone contract.
- DPRB against actual decoder exports: NOT RUN.
- E.3.6.11: NOT COMPLETE.
- PR #128: OPEN / DRAFT / UNMERGED.

### Exact-head validation note
This work changes documentation only. The push will trigger Windows workflows. Do not claim qualification until the new final commit SHA is queried and the corresponding workflow runs conclude successfully. Prior runs on HEAD `6b5f10622ff4382a8b8334e0d1191afc948e10d6` do not qualify later documentation commits.


### Final plan synchronization — 2026-12-04

- Master development plan `Docs/AI-DEVELOPMENT-PLAN.md` now explicitly supersedes the previous vendor-manual request path with the user-directed no-contact GitHub-only strategy. It prohibits promoting implementation consensus into E.3.6.7 normative truth.
- Latest completed governance/source-audit commit before this session-state update: `8e7ff2839c25b378286f837974bedcce5bf6858f`.
- Active milestone tracker: `Docs/H4.0-E.3.6.5-Authority-Reentry-Next-Milestones.md`; active evidence report: `Docs/H4.0-E.3.6.5.6-AMD-ROCm-GitHub-Only-Source-Pivot.md`.
- R1 Intel/AMD request drafts and contact-routing record are archived and marked SUPERSEDED / DO NOT SEND.
- The no-contact engineering target sequence is NC.1 license/source ledger, NC.2 AOCL-Utils CPUID boundary, NC.3 AMD CPU profile layer, NC.4 licensed non-normative decoder-oracle matrix, NC.5 non-normative compatibility corpus; separate GFX-NC.1 AMDGPU ISA source inventory.
- No vendor contact occurred. No manual/PPR/ROCm ISA payload, AOCL SimNow profile data, or third-party mirror payload was ingested.
- Exact normative gates remain unchanged: positive normative source admission BLOCKED; E.3.6.6 BLOCKED; E.3.6.7 0 / NOT_FROZEN; Decoder A/B NOT AUTHORIZED under existing normative contract; DPRB NOT RUN; E.3.6.11 NOT COMPLETE.
- The documentation push triggers Windows Actions. Do not claim exact-head workflow success until the resulting runs are queried for the final session-state commit.


### Final repository and qualification checkpoint — 2026-12-04

- Latest prior session-state commit: `bcfd889f6911b06ef47c1c90e58fbcf213fa53c8`.
- The issue register no-contact update is committed at `7f8e9cb8c133180d0b674b1c8f587cd97727c218`.
- The master development plan no-contact update is committed at `8e7ff2839c25b378286f837974bedcce5bf6858f`.
- The detailed no-contact source pivot report is committed at `5be6021a9ac951386ce1eced503d518917514c13`.
- The authority milestone plan, README and R1 archive markers are updated in subsequent commits recorded by GitHub. Intel R1.1, AMD R1.2 and contact-routing R1.3/R1.4 are archival **SUPERSEDED / DO NOT SEND** documents.
- GitHub issue #8 body and issues #133/#134 comments were updated to record the user's explicit no-contact direction, source classifications, license boundaries and unchanged normative gate state.
- PR #128 was rechecked: OPEN / DRAFT / UNMERGED.

**Windows qualification at the latest observed commit `bcfd889f6911b06ef47c1c90e58fbcf213fa53c8`:**
- PE32+ DLL Export Profile run `47331715992`: COMPLETED / SUCCESS.
- Stage 7A run `47331716136`: IN_PROGRESS at the check.
- The successful DLL profile run is documentation-head regression evidence only. It does not validate source licensing, source authority, CPUID data provenance, normative vectors or decoder/DPRB gates.
- The in-progress Stage 7A run is not reported as a pass. Any subsequent session-state commit requires a fresh exact-head run lookup.

**Next actionable work:** NC.1 repository/file-license ledger; then NC.2 AOCL-Utils CPUID source boundary. Before any file is incorporated, record its pinned blob SHA, individual header/license, root license and NOTICE obligations, third-party provenance, permitted distribution conditions and intended use. Quarantine the SimNow mock profiles until their specific data provenance and file-level license are independently established. Keep GPU ISA work under a separate GFX namespace.

**No-contact directive remains active:** do not send permission requests, emails, portal submissions or other licensing inquiries to Intel or AMD.


## Latest session entry — 2026-12-04 — NC.1-A user-linked payload/compiler source audit

**Starting branch:** `audit/h4-e36-2-decoder-contract`  
**Starting HEAD:** `ab629571a90d5c1c28d8d5692507eb6f9de00331`  
**PR #128:** OPEN / DRAFT / UNMERGED.  
**Task:** inspect the user-provided AMD/compiler/driver repositories and complete the bounded NC.1 source-audit files.

### Files added
- `Docs/H4.0-E.3.6.5.6.1-Linked-Payload-Repository-Audit.json` — pinned source candidate records (repository commits, tree SHAs and inspected Git blob IDs), license evidence and disposition.
- `Docs/H4.0-E.3.6.5.6.1-Linked-Payload-Repository-Audit.md` — technical findings and next actions.
- `Tools/NC_1/linked_payload_audit.py` — offline fail-closed ledger validator.
- `Tests/NC_1/test_linked_payload_audit.py` and `Tests/NC_1/run_tests.py` — adversarial tests and isolated runner.
- `.github/workflows/nc1-linked-payload-audit.yml` — Windows exact-head test workflow.
- `Tests/NC_1/README.md` — test invocation.

### Findings and decisions
- The old AMD OpenCL miscompile reproducer is a differential-testing example, not a Sharnou AMD64 defect. The inspected tree has no root LICENSE; its Makefile uses g++ and OpenCL. The README's suggested source edit changes the expression rather than proving a compiler repair.
- AMD-SP glitch research is excluded from compiler/Engine integration; no operational exploit payload was inspected or executed.
- The atieclxx and RadeonReset projects are OS/driver workarounds, not compiler inputs; no registry, ACL, device, service or driver mutation was run.
- AMD OPTIMA is an enterprise data platform; AMD IRON is an XDNA NPU API; neither is an x86 CPU ISA source.
- AMD AOCL-Utils remains the best CPU-side CPUID/Zen/feature profile lead, but only file-by-file license/dependency reviewed files can be considered. Its SimNow mock profile set remains quarantined.
- ROCm AMDGPU/GFX950 ISA is routed to a separate GFX workstream, never the AMD64 catalog.
- The stability-fix topic leads to Khotyz/AMDSTABILITYOPTIMIZER, a privileged Windows registry/service/power/display configuration utility. It is not to be executed or integrated.

### Tests / evidence
- Local preflight: **15/15** audit-ledger tests passed on Python **3.13.5**, using the standard library only.
- This was static metadata/source inspection plus offline ledger testing. No external payload was downloaded to Sharnou or executed; no Sharnou compiler build or Windows runtime test was performed.
- The new Windows workflow is the required exact-head CI evidence; qualification is PENDING until its run completes on the resulting commit.
- At the starting HEAD `ab629571a90d5c1c28d8d5692507eb6f9de00331`, the previously queried Windows push workflows were Stage 7A run **47331879816** and PE32+ DLL Export Profile run **47331879753**, both SUCCESS. They are predecessor-head regression evidence only, not qualification of this new commit.

### Status
- NC.1 user-linked repository screen: COMPLETE_STATIC_AUDIT.
- NC.1 complete repository/file license ledger: PARTIAL_OPEN.
- NC.2 AOCL-Utils CPUID boundary: NEXT.
- E.3.6.5 normative allowlist 0; E.3.6.6 instruction forms 0; E.3.6.7 corpus 0 / NOT_FROZEN.
- Decoder A/B NOT AUTHORIZED; DPRB NOT RUN; E.3.6.11 NOT COMPLETE.
- No vendor contact occurred or is authorized by this task. No source, compiler, PE output, or frozen baseline was changed.

**Next action:** complete NC.2 AOCL-Utils per-file license/header/dependency review, keeping mock data excluded. Do not promote the source-audit result into normative AMD64 authority.

### Exact-head qualification closure — NC.1-A, 2026-12-04

The final source-ledger/test/workflow commit `d874e7c74ef9c0568b8acda7ead48eb1fc520bbf` completed exact-head Windows Actions qualification:

- NC.1 Linked Payload Source Audit [run 47334417578](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47334417578), job `145046012186`: SUCCESS; **13/13** tests, 0 failures, 0 errors, 0 skips.
- Sharnou Compiler Stage 7A [run 47334417408](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47334417408), job `145046012115`: SUCCESS.
- Sharnou PE32+ DLL Export Profile [run 47334417438](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47334417438), job `145046012039`: SUCCESS.

These runs all identify the same exact commit `d874e7c74ef9c0568b8acda7ead48eb1fc520bbf`. The NC.1 run qualifies only the offline audit validator/test workflow. Stage 7A and DLL results preserve the existing compiler regression/ABI scope; neither constitutes a decoder qualification. No external payload was acquired, built, or executed. No OS driver/service/registry/device state was modified.

**Disposition:** user-linked NC.1 repository screen COMPLETE_STATIC_AUDIT; full NC.1 license ledger PARTIAL_OPEN; next bounded task NC.2 AOCL-Utils per-file CPUID source/license/dependency review. E.3.6.5 normative allowlist remains 0; E.3.6.6 instruction forms 0; E.3.6.7 remains 0 / NOT_FROZEN; Decoder A/B NOT AUTHORIZED; DPRB NOT RUN; E.3.6.11 NOT COMPLETE. PR #128 remains OPEN / DRAFT / UNMERGED.

## Latest session entry — 2026-12-04 — NC.2 AOCL-Utils CPUID file-level source boundary

**Starting branch:** `audit/h4-e36-2-decoder-contract`  
**Starting HEAD:** `107094d132e60ce1718bdf35298fb5399c143811`  
**Tracking:** [Issue #147](https://github.com/Sharnou/Sharnou-Compiler/issues/147)  
**PR #128:** OPEN / DRAFT / UNMERGED.

### Upstream and license evidence
- AOCL-Utils 6.0.0 exact commit: `059f9a41719c6586507ad6f0bd9095565a1bbbf1`.
- Exact Git tree: `cf53c91406151ad2be61a92738980430a85d9f4b`.
- Root `License.txt` declares file-by-file BSD-3-Clause/MIT/NCSA licensing. The selected C-core files were individually inspected and carry BSD 3-Clause headers.
- Root `NOTICES.txt` identifies GoogleTest 1.17.0 BSD-3-Clause for test infrastructure only.
- The new ledger stores exact Git blob SHA-1s and Git tree byte sizes; these are not raw-file SHA-256 claims.

### Selected candidate and exclusions
The minimal BSD-3-Clause source-reuse candidate is exactly:
1. `SDK/Include/Capi/au/cpuid/cpuid_core.h`
2. `SDK/Include/Capi/au/cpuid/cpuid_flags.h`
3. `SDK/Include/Capi/au/cpuid/au_platform.h`

No source was copied into Sharnou. The files are not a compiler/runtime dependency. C++ wrappers, their Au SDK/Status/Error closure, CMake build definitions, generated single-header and test support are separately classified and excluded from the minimal Sharnou candidate. The generator `scripts/tools/unify_cpuid.py` has no file-level license header in the inspected content and is excluded.

### Static correctness blockers
- Windows `au_cpuid_raw` only forwards ECX subleaf through `__cpuidex` for a narrow pair of leaves; do not reuse that Windows path unchanged.
- `usable` flags are set identically to `avail`; no XGETBV/XCR0 validation exists in the pinned core. Treat as CPUID-observed flags only, not OS-usable ISA.
- Zen generation mapping comments identify `MockTest.hh` as ground truth; do not use the mapping while its SimNow profile evidence is quarantined.
- Feature-map rows lack per-row normative source locations and independent derivations; they remain non-normative.
- Family parser is limited to known AMD families 17h–1Bh and clamps others to UNKNOWN.

### Quarantine and execution
- SimNow subtree `029f318279c18a10696c922d0486595d4ac1c098`: 255 file blobs / 85 directories. Contents were not fetched/read/parsed; per-file data provenance/license remains unresolved.
- AOCL build/tests: 0. Native CPUID execution: 0. Sharnou source files copied: 0. Vendor contacts: 0.
- No MSVC, Clang, CMake, GCC, assembler, linker or other external toolchain was invoked.

### Status
- NC.1 user-linked repository screen: COMPLETE_STATIC_AUDIT.
- NC.1 AOCL file/license ledger: COMPLETE_FOR_DECLARED_CPUID_CLOSURE.
- NC.1 full repository-wide license census: PARTIAL_OPEN.
- NC.2 AOCL CPUID source boundary: COMPLETE_STATIC_AUDIT_PENDING_WINDOWS_LEDGER_CI.
- Three BSD-3-Clause file reuse candidates identified; no direct Sharnou integration.
- E.3.6.5 normative allowlist 0; E.3.6.6 forms 0; E.3.6.7 corpus 0 / NOT_FROZEN; Decoder A/B NOT AUTHORIZED; DPRB NOT RUN; E.3.6.11 NOT COMPLETE.

**Next target:** define a separately scoped Sharnou-native CPUID observation contract/adapter, with leaf+subleaf fidelity, four-register result, OS-state-usable feature separation, and calibrated per-core affinity behavior. Do not import AOCL wholesale or promote its CPUID observations into normative AMD64 instruction data.

## NC.2 exact-head qualification closure — 2026-12-04

**Final code/test/workflow HEAD:** `15b2be2f1474b064ef2ad031188e2a6164e6b7a8`  
**Tracking:** [Issue #147](https://github.com/Sharnou/Sharnou-Compiler/issues/147)  
**Windows evidence:** [NC.2 run 47338229086](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47338229086), job `145059002105`, SUCCESS.

- NC.2 offline validator/test runner: **19/19**; 0 failures; 0 skipped.
- All 48 ledger file records match the upstream pinned Git tree's blob IDs and byte sizes; 0 mismatches after correcting the `cpuid_core.h` tree size to 59,519 bytes.
- First run [47337663415](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47337663415) preserved a two-assertion mismatch between the status string in the ledger and validator/test expectation. The expectation was corrected; [run 47337843579](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47337843579) passed 19/19, and final exact-head run 47338229086 passed 19/19.
- This is static file/license/dependency ledger qualification only. AOCL was not built; CPUID was not executed; no source was copied; SimNow remained unread/quarantined; no external toolchain or vendor contact occurred.

**NC.2:** WINDOWS_CI_PASS_19_OF_19. Three BSD-3-Clause source-reuse candidates identified, not imported. NC.1 whole-repository-wide license census remains PARTIAL_OPEN. E.3.6.5 normative allowlist 0; E.3.6.6 forms 0; E.3.6.7 corpus 0 / NOT_FROZEN; Decoder A/B NOT AUTHORIZED; DPRB NOT RUN; E.3.6.11 NOT COMPLETE.

**Next target:** NC.3 design-only Sharnou-native CPUID observation contract: exact leaf/subleaf input, EAX/EBX/ECX/EDX output, separate CPUID-reported and OS-usable capabilities, explicit unsupported/failure states, and a safe per-core affinity/snapshot contract. Do not implement until its scope, tests and Windows observation evidence are specified.


## NC.3 design session — 2026-12-04

- Starting branch: `audit/h4-e36-2-decoder-contract`. The branch name was confirmed through GitHub branch search. The current starting commit SHA was not independently exposed by the branch-search connector; do not infer it from stale issue snapshots. Design commits: `d787a54e27a923052899f5d3304a9f080bb826b0` (design document) and `d591851aec9d31af8f094fe78f20e582ad06ca0b` (machine-readable contract). Resulting design head: `d591851aec9d31af8f094fe78f20e582ad06ca0b`.
- Created tracking issue [#149 — NC.3 Sharnou-native AMD64 processor observation contract](https://github.com/Sharnou/Sharnou-Compiler/issues/149).
- Added `Docs/NC.3-Sharnou-Native-AMD64-Processor-Observation-Design.md` and `Docs/NC.3-Processor-Observation-Contract.json`; README links added.
- Contract preserves exact 32-bit EAX leaf and ECX subleaf; captures EAX/EBX/ECX/EDX atomically; separates `CPUID_REPORTED` from `OS_USABLE`; gates XGETBV(0) on CPUID.1 XSAVE/OSXSAVE; records feature-specific XCR0 and additional OS permission requirements; identifies logical processors by (Group, Number); specifies affinity save/restore and topology-change outcomes; and distinguishes SUCCESS, unsupported, unavailable, failed, not-attempted and topology-changed outcomes.
- REA is mandatory for every external code/data/documentation item before copying, adaptation or redistribution. NC.2's BSD-3-Clause obligations are explicitly retained: source notice/conditions/disclaimer, binary redistribution notice, and no endorsement using contributor names without specific permission. This is an engineering compliance record, not legal advice. SimNow remains quarantined.
- User constraints are encoded: no C++ wrappers/source, no CMake, no external program download/install on the user's PC, no external compiler/assembler/linker/toolchain, and no vendor contact.
- Evidence: REPOSITORY PRESENT / STATIC REVIEWED for design artifacts only. No CPUID or XGETBV instruction executed; no XCR0 read; no affinity changed; no native implementation, Windows runtime test or build performed. NC.3 implementation is NOT AUTHORIZED until separate design acceptance and implementation scope.
- NC.1/NC.2 licensing/source findings do not grant any source import. The three AOCL files remain optional BSD-3-Clause source-reuse candidates, not dependencies. No C++ wrapper, CMake file, SimNow data or external executable was added.
- Existing normative boundaries unchanged: E.3.6.5 source admission BLOCKED; E.3.6.6 BLOCKED; E.3.6.7 corpus 0 / NOT_FROZEN; Decoder A/B NOT AUTHORIZED; DPRB NOT RUN; E.3.6.11 NOT COMPLETE. PR #128 remains OPEN / DRAFT / UNMERGED (not modified in this session).
- Next: review the NC.3 design/JSON contract, then only after acceptance open NC.3A contract-schema/validator work. No implementation or hardware qualification is implied.


## NC.3A — exact-head Windows contract qualification (2026-12-04)

- **Starting project branch/head:** `nc3a/processor-contract-validation` created from parent branch `audit/h4-e36-2-decoder-contract` at `5438dab18ee7668595d1211842bc2e51820ad87f`. This isolates NC.3A from PR #128 and leaves the PR #128 branch/head unchanged.
- **Final code/test/workflow head qualified:** `54b1e164e3dbb7146a4ef41edd6e95c4ebf364a3`. Documentation-only follow-up commits do not alter those qualified code/test/workflow blobs.
- **Windows qualification:** run [47343719150](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47343719150), job `145077993075`, Windows Server 2025, pre-provisioned Python 3.12.10. Result: **62/62 passed, 0 failures, 0 errors, 0 skipped**, contract errors 0, qualification `WINDOWS_CI_PASS_STATIC_CONTRACT_VALIDATION_ONLY`.
- **Evidence artifact:** [15847431149](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47343719150/artifacts/15847431149), 461 bytes, SHA-256 `8e12bafbcc8a4f72a0702bf0ebc06a77a684d6e3c1024322b84c357eeb4748ea`.
- Files: `Schemas/NC3/processor-observation.schema.json`, `Tools/NC_3A/contract_validator.py`, `Tests/NC_3A/test_contract_validator.py`, `Tests/NC_3A/run_tests.py`, `.github/workflows/nc3a-processor-contract.yml`, `Docs/NC.3A-Contract-Schema-and-Adversarial-Validation.md`.
- Adversarial gates cover malformed uint32 leaf/subleaf inputs, exact leaf/subleaf/processor pair preservation, atomic four-register results, illegal registers on non-success statuses, separate feature-state contradictions, XSAVE/OSXSAVE prerequisite gating, uint64 XCR0 boundaries, affinity setup/restore/target-attribution failures, topology changes, missing/duplicate processor records, strict JSON duplicate-key and BOM rejection, and user-PC program-install policy.
- First run [47343490231](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47343490231) caught a schema uint64 maximum rounding defect introduced while serializing the schema with JavaScript Number. The schema now stores the exact decimal uint64 limit; run [47343711856](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47343711856) passed 58/58 and final run 47343719150 passed 62/62. Failed evidence is retained.
- User-PC install/download rule: **Sharnou Engine.exe is the sole permitted program**; all other standalone programs and tool installs are prohibited. The GitHub runner used its already-provisioned Python; no setup/install step or package installation occurred. No program was installed on the user's PC.
- No CPUID or XGETBV instruction ran; no XCR0 was read; no affinity was changed; no native executable built; no source code or dataset copied. NC.3A validates record models only.
- E.3.6.5 source admission remains blocked; E.3.6.6 BLOCKED; E.3.6.7 0 / NOT_FROZEN; Decoder A/B NOT AUTHORIZED; DPRB NOT RUN; E.3.6.11 NOT COMPLETE. PR #128 remains OPEN / DRAFT / UNMERGED and its head was not changed.
- Next: NC.3B readiness review and Sharnou-native CPUID primitive scope; do not execute instructions until native backend encoding, ABI, import-table and Windows qualification requirements are separately accepted.


## NC.3B.1 — page-probe fix qualified; CPUID remains NO-GO (2026-12-04)

- Active branch: nc3b/readiness-audit. Starting NC.3B head was 75b3e84c7780c383a3ebead2ee20fb805df1b4b0. Final NC.3B.1 combined code/test/workflow head: 1d18c5110fa23061510c86f928b3da0a9d985256.
- NC.3B audit and machine decision: Docs/NC.3B-Native-CPUID-Readiness-Audit.md and Docs/NC.3B-Readiness-Decision.json. Tracking issue #151.
- Fixed the old single SUB RSP prologue: Stage0 now emits a Sharnou-owned page-step probe, touches intermediate pages and exact target, then changes RSP. No __chkstk, CRT, external helper, C++, C++ wrapper, CMake or new import.
- Added 300-local example, Build/Run integration and separate Tests/Test-StackProbe.ps1; original frozen Test-Stage7A.ps1 blob restored unchanged at 80d8df1c9a6da7c8fb6f2b414c2929f07ba44804 and Stage 7A remains 23 tests.
- Combined exact-head Windows compiler/R2.6/R2.7/stack-probe run [47352333507](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47352333507), job 145107728603: success; R2.6 170/170; R2.7 158/158; Stage 7A 23/23; stack-probe step success; R2.7.10 evidence binding 124 files pass. Artifact 15848224686 (12,213 bytes; SHA-256 7457e700103be927e3d7acf3bcddbbf8078290ae77a52ede318849665cfaebbe).
- Same-head DLL/host/ABI run [47352333682](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47352333682), job 145107729030: DLL 26/26; host invocation 33/33; String ABI 11/11; Stage 7A 23/23; stack probe 4/4. DLL SHA-256 59a7ae4630a39a0ac65cd884426f7c457f56abcf933ca2fb1ea23b67a7aaf0a2; artifact 15850512264 (4,459 bytes; SHA-256 b8c4a251612f0017ff4b816551cd51e9391833d9709d6876e2c9784111bcec33).
- Isolated NC.3B.1 run [47352234261](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47352234261), job 145107387280: 4/4; 0x36A0 frame; output 300; executable SHA-256 903C45CDF3A0BFE11F09B9D9EB0C34684F01610CAB00FF293C1CA571211D743F.
- Qualification only covers the 0x36A0 multi-page frame tested; exact 0x1000/0x1010 edge sizes and alternate page-size behaviors remain follow-up validation. General .pdata/.xdata unwind policy remains separate and open.
- **CPUID remains NOT AUTHORIZED.** RBX preservation is not yet proven; unwind strategy is not closed; four-register buffer ABI is not frozen. No CPUID/XGETBV executed, no hardware profile collected.
- Next: NC.3B.2 RBX preservation and caller sentinel; NC.3B.3 unwind strategy; NC.3B.4 four-register buffer wire ABI; NC.3B.5 disabled-execution emitter fixture; then NC.3B.6 GO/NO-GO checkpoint.
- E.3.6.5 source admission BLOCKED; E.3.6.6 BLOCKED; E.3.6.7 0 / NOT_FROZEN; Decoder A/B NOT AUTHORIZED; DPRB NOT RUN; E.3.6.11 NOT COMPLETE. PR #128 and PR #150 remain open/draft/unmerged and untouched.


## NC.3B exact candidate cross-gate validation — 2026-12-04

- Final candidate head: `2e303b5f27ca2da9a527b2a68dd23fbf015bebc1`; branch nc3b/readiness-audit; PR #152 OPEN / DRAFT / UNMERGED.
- Windows run [47354563013](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47354563013), job 145115539780: SUCCESS on exact head; NC.3A 62/62 (0 failures/errors/skips); R2.6 170/170; R2.7.1–R2.7.10 158/158; Stage 7A 23/23; NC.3B.1 stack-probe 4/4; R2.7.10 evidence binding PASS for 124 inputs.
- Artifact 15851541082: 12,205 bytes; ZIP SHA-256 `08bca1aad403d38e7a4060ffb524642a85821ec512c2632ce5323966f26b9fd1`.
- NC.3A suite was added to the NC.3B branch workflow and rerun against the candidate head. It is static schema/semantic contract validation and does not execute CPUID/XGETBV or change affinity.
- NC.3B.1 stack probe remains WINDOWS_CI_PASS_PAGE_PROBE_AND_LARGE_FRAME; tested frame 0x36A0, output 300. Separate DLL/host/ABI qualification remains 26/26, 33/33, 11/11, Stage 7A 23/23, stack-probe 4/4 on code/test head 1d18c5110fa23061510c86f928b3da0a9d985256.
- The NC.3B decision is still NO_GO_FOR_CPUID_EXECUTION. RBX preservation, unwind policy, and wire ABI still block CPUID. Next is NC.3B.2 RBX preservation/caller sentinel; then NC.3B.3 unwind; NC.3B.4 wire ABI; NC.3B.5 emitter fixture with execution disabled; NC.3B.6 GO/NO-GO.


## A4-C / A4-C.1 live candidate update — 2026-12-16

### Accepted predecessor
- A4 (#222) remains ACCEPT for its bounded four-import slice.
- A4-B (#223) is CLOSED / ACCEPTED after independent Windows reproduction and artifact review.
- A4-B accepted source SHA: `49f0ec1d2ba198829456f6009507d217bfcbcc44`.
- New A4-C branch `a4/a4-c-native-pointers-buffers-20261214` was confirmed identical to this exact base before candidate files were added.

### Generated A4-C.1 candidate
- Parent issue #224; first submilestone issue #241.
- Draft PR #242: `a4/a4-c-native-pointers-buffers-20261214` → `a4/a4-b-win64-runtime-20261212`.
- Candidate code head before this state-documentation commit: `d583495492868200f86d4b87c3b3ddd230727fff`.
- Added `Tools/SharnouNativeMemory.psm1`, `Manifests/Win64NativeMemory.v1.json`, `Tests/Test-A4C1NativeMemoryContracts.ps1`, `.github/workflows/a4-c1-native-memory-contracts.yml`, and `Docs/A4-C-Native-Pointers-Buffers-Implementation-Contract.md`.
- Scope is contract/type-descriptor infrastructure only. It distinguishes NativePointer<T> from HANDLE and NativeBuffer<T> from Win64 by-value arguments; supports a deliberately bounded U8/I32 descriptor profile, fixed buffer limit, lexical owner/lifetime and synchronous borrow metadata.
- It does not yet add compiler source-language syntax, pointer constructors, compiler lifetime analysis, frame allocation, emitted pointer operations, real native borrowing, or read/write buffer runtime behavior.

### Evidence disposition
- Static repository changes are present.
- GitHub Actions lookup returned no push or pull-request workflow run for the candidate head. No Windows test output or evidence artifact has been inspected.
- **A4-C.1: GENERATED / NOT QUALIFIED.**
- **A4-C overall: DEFER / NOT ACCEPTED.**
- PR #242 remains OPEN / DRAFT / UNMERGED. No merge, promotion or release.

### Generated submilestones
- #241 A4-C.1 descriptor contract.
- #243 A4-C.2 compiler type identity and signature binding.
- #244 A4-C.3 safe pointer construction and lexical lifetime analysis.
- #245 A4-C.4 fixed-capacity buffer layout and guard regions.
- #246 A4-C.5 synchronous native-call borrowing and runtime.
- #247 A4-C.6 independent verifier and aggregate qualification.
- A4-D remains issue #225 and is blocked until A4-C is accepted.

**Next evidence operation:** obtain a Windows exact-head run for PR #242, download and inspect its artifact, and reconcile any test/validator defects before assigning A4-C.1 a disposition.

## A4-C.1 exact-head Windows result and evidence inspection — 2026-12-16

The earlier entry stating that no Windows run was observed is superseded by this exact-head result. PR #242 candidate head `5cd5780b6b0ac3cdaefd93211cacfbb09a52e731` ran workflow [49679281806](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/49679281806), job `windows-exact-head`, on Windows x64 (OS build 10.0.26100.0), PowerShell 7.6.10 / Core, .NET 10.0.15. All job steps completed successfully. Evidence artifact [16946115509](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/49679281806/artifacts/16946115509) was downloaded and inspected. Its ZIP SHA-256, independently recomputed from the downloaded bytes, is `38184c642449f317b6be216189e6950e78e3f1462937fb8505c001f86c66f446`, matching the GitHub artifact digest. The archive contains the evidence JSON and hostile invalid-manifest fixture.

The report binds exact source SHA `5cd5780b6b0ac3cdaefd93211cacfbb09a52e731`, reports 12 positive assertions + 27 negative mutation rejections = 39 total, 0 failures, and `PASS_CONTRACT_ONLY`. It records module SHA-256 `9a71313fba0f205499d06bfda2d94726275b3bc78ef61367bec8a79ed65a2992`, manifest SHA-256 `377b976b9cfcccf0a54378af34c2e5180771ed7606f413abf55b6753ee3f3703`, test SHA-256 `614b7a8689c0c240bbee464e22597a1ea321536b99e9bc5829889ebf9f1408ef`, and malformed-fixture SHA-256 `cf2017f54b7c87f3ddffff3ebec75ab5761a0d78d9145090f9735cd669739c01`. The report includes rejection checks for duplicate JSON keys and malformed UTF-8.

**Evidence classification:** WINDOWS_CI_PASS — contract-only test execution; artifact ZIP and evidence report inspected. **Not established:** independent second-run reproduction, compiler source/type-checker integration, source-level pointer construction, lifetime enforcement in compiler code, frame allocation, emitted pointer/buffer accesses, native caller/probe execution, guard enforcement at runtime, or actual output-buffer semantics. The workflow runs PowerShell Core, not the user's Windows PowerShell 5.1 environment; no user-PC execution is claimed.

**Disposition: A4-C.1 remains DEFER / NOT ACCEPTED pending independent review/reproduction and the remaining C1 acceptance requirements. A4-C remains DEFER / NOT ACCEPTED.** PR #242 remains OPEN / DRAFT / UNMERGED. A4-C.2 #243 remains blocked on C1 ACCEPT; C3–C6 remain sequentially blocked. A4-D #225 remains blocked on aggregate A4-C ACCEPT. No merge, default-branch promotion, release, or broad pointer/FFI capability is authorized.


## A4-C.1 capacity-ceiling repair and exact-head Windows rerun — 2026-12-16

Static review of the first C1 artifact found a real policy defect: the descriptor helper and manifest validator accepted a widened maximum-buffer policy up to 65536 bytes, while the C1 v1 contract specifies a maximum of 4096 bytes. The defect was repaired in `Tools/SharnouNativeMemory.psm1`; negative tests were added in `Tests/Test-A4C1NativeMemoryContracts.ps1` for an 8192-byte manifest policy and a caller-supplied widened validator ceiling.

- Repair commit: `079d3e9035ec657db5d2cfe88f24b1641500b66f`.
- Regression-test commit and exact tested source head: `792b4df35c1c9c84e20b51bccfb832959af5079e`.
- Windows exact-head push workflow: [run 49679592836](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/49679592836), job `windows-exact-head`, SUCCESS; all steps completed.
- Artifact: [16945996297](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/49679592836/artifacts/16945996297); downloaded and inspected. ZIP SHA-256 independently recomputed from downloaded bytes: `51dc3c04143af59372ef2570f157c79b4907f0685d1ea7d07855b7fa5fda1ef7`, matching the GitHub artifact digest.
- Evidence report binds exact source SHA `792b4df35c1c9c84e20b51bccfb832959af5079e`, Windows x64 OS build 10.0.26100.0, PowerShell 7.6.10 Core / .NET 10.0.15, 12 positive + 29 negative = 41 assertions, 0 failures, result `PASS_CONTRACT_ONLY`.
- Reported module SHA-256: `b589d2a04cf7ab1a98cd758f776810ab4b3949a6c41c84d60891fd8d35bc1b6f`; manifest SHA-256: `377b976b9cfcccf0a54378af34c2e5180771ed7606f413abf55b6753ee3f3703`; test SHA-256: `d6ab44ad60da7c89b4dedfbd03c114a3fcd2def954814fdce8b2c3cd68ad03ef`; hostile fixture SHA-256: `cf2017f54b7c87f3ddffff3ebec75ab5761a0d78d9145090f9735cd669739c01`. The hostile fixture hash was independently recomputed and matched.

The earlier 39/39 run at `5cd5780b6b0ac3cdaefd93211cacfbb09a52e731` is superseded for current candidate qualification; it predates the 4096-byte ceiling repair. The repaired exact-head result is a **WINDOWS_CI_PASS for descriptor/manifest contract tests only**. It does not establish compiler type-system integration, pointer construction, compiler lifetime enforcement, frame layout, emitted memory access, native caller/probe execution, or actual runtime bounds enforcement. A separate independent reproduction/review is still required.

**Disposition: A4-C.1 remains DEFER / NOT ACCEPTED pending independent review/reproduction and the remaining acceptance mapping. A4-C remains DEFER / NOT ACCEPTED.** PR #242 remains OPEN / DRAFT / UNMERGED. A4-C.2 #243 remains blocked on C1 ACCEPT; #244–#247 remain sequentially blocked; A4-D #225 remains blocked on aggregate A4-C ACCEPT. No merge, default-branch promotion, release, or general pointer/FFI capability is authorized.


## A4-C.1 independent review disposition and A4-C.2 implementation start — 2026-12-16

A4-C.1 issue #241 has been independently reviewed and accepted for the bounded descriptor/manifest contract only. The exact qualified C1 code/test head is `8ee058d27dfb46c508d4e717855d42318593939b`; the two exact-head Windows runs are [49680654784](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/49680654784) and [49680662439](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/49680662439), each 46/46 (13 positive + 33 negative), 0 failures, with artifacts downloaded, inspected and SHA-256 verified. A separate Python policy validator independently reproduced the contract and all 33 negative mutations. The 4096-byte cap, 16-byte guard extent, quotient-based count validation, duplicate-key/UTF-8 rejection and expected diagnostic checks were verified. C1 does not qualify compiler pointer semantics or runtime behavior.

A4-C.2 implementation has now started on separate branch `a4/a4-c2-compiler-memory-types-20261216`, directly based on accepted C1 head `8ee058d27dfb46c508d4e717855d42318593939b`. Current implementation scope includes compiler-owned identity registry, closed versioned descriptor-only native-memory signature manifest, NativePointer<T>/Handle/scalar separation in compiler AST and function parameters, qword parameter homing/local forwarding, AST/type audit sidecar, positive/negative compiler fixtures, PE inspection, and exact-head Windows regression workflow.

Latest observed exact-head Windows run: [49684641702](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/49684641702), tested head `9d09b86faafca3a01ad50b110d581c004b2f654a`. The dedicated A4-C.2 compiler identity/signature test step completed successfully. The subsequent inherited A4 typed-native-import regression failed; later ABI planner and A4-B steps were skipped. The failure's underlying output has not been reliably extracted in this session, so its cause remains UNRESOLVED rather than guessed. The latest change addressed the compiler type-audit sidecar's pointer-versus-buffer optional fields; this change is on the exact C2 branch, and a further exact-head run is required.

**Disposition:** A4-C.1 ACCEPT — descriptor/manifest contract only. A4-C.2 GENERATED / IN PROGRESS / NOT QUALIFIED. A4-C #224 remains DEFER / NOT ACCEPTED. PR #242 remains OPEN / DRAFT / UNMERGED. No C2 PR, merge, default-branch promotion, release, source pointer constructor, buffer allocation/indexing/dereference, native borrowing, or probe import/runtime is authorized by the present evidence. A4-C.3–C.6 and A4-D remain gated by predecessor acceptance.


## 2026-12-16 — A4-C.3 qualification and A4-C.4.1 generation

The A4-C parent state is reconciled with the current accepted issue records:

- A4-C.1 #241: ACCEPTED — closed descriptor/manifest contract only.
- A4-C.2 #243: ACCEPTED — compiler type identity/signature binding.
- A4-C.3 #244: ACCEPTED — compiler-controlled pointer construction and lexical lifetime analysis. Exact qualified source head: 639e56e90f2744ff189c80cd5087a1ca821140d0. The issue's evidence record reports two successful exact-head Windows runs and completed artifact/raw-PE review.
- A4-C.4 #245: NEXT / ELIGIBLE; NOT QUALIFIED.
- A4-C.5 #246: BLOCKED on C4 acceptance.
- A4-C.6 #247: BLOCKED on C1–C5 acceptance.
- A4-C #224: DEFER / NOT ACCEPTED.
- A4-D #225: BLOCKED pending aggregate A4-C acceptance.

### Generated A4-C.4.1 candidate

Child issue #248, “A4-C.4.1 — Deterministic NativeBuffer frame-layout planner,” was created under #245. Branch `a4/a4-c4-buffer-frame-layout-20261216` starts directly from the accepted C3 source head above. Candidate code/document commit: `99ca4aa21c28d7bbf92d5de3c3fe8ae78649c50d`.

Generated files:
- `Tools/SharnouNativeBufferLayout.psm1`: closed U8/I32 layout request validation, checked offset arithmetic, descriptor/payload/guard/padding planning and separate record recomputation.
- `Tests/Test-A4C4BufferFrameLayout.ps1`: positive, boundary, policy/ownership, overflow and tamper-rejection fixtures.
- `.github/workflows/a4-c4-buffer-frame-layout.yml`: Windows x64 exact-head workflow.
- `Docs/A4-C.4.1-NativeBuffer-Frame-Layout-Planner.md`: contract and limitations.
- Updated `Docs/A4-C-Native-Pointers-Buffers-Implementation-Contract.md` to identify the C4.1 child and its planner-only boundary.

Workflow run `49765323189` was observed for exact source SHA `99ca4aa21c28d7bbf92d5de3c3fe8ae78649c50d`; its initial status was QUEUED. No Windows test result or artifact has yet been inspected in this record. The expected fixture matrix is 15 positive/contract assertions and 27 negative rejections, but these remain planned counts until a real run confirms them.

**Current classification:** A4-C.4.1 GENERATED / WINDOWS EXECUTION PENDING / NOT QUALIFIED. It is planner-only and does not yet add NativeBuffer source syntax, change the real compiler frame allocator, emit descriptor/guard instructions, or execute buffer borrowing. C4 remains NOT QUALIFIED; C5/C6/aggregate/A4-D gates remain unchanged.


## 2026-12-16 — A4-C.4.4 guard lifecycle implementation candidate created; qualification pending

### Evidence-backed predecessor state
- C1 #241, C2 #243, C3 #244: ACCEPTED.
- C4.1 planner #248: ACCEPTED for deterministic layout planning.
- C4.2 object model #249: ACCEPTED for compiler-owned local semantic records.
- C4.3 live frame integration #251: CLOSED / ACCEPTED at exact tested source SHA `fc2464a7b4a15c3b5a72ed1ce0c2dcddf02b33d0`; Windows x64 workflow #49776862028 SUCCESS; artifact #16988376857 ZIP digest independently recomputed and matched GitHub.
- Parent C4 #245 remains OPEN / NOT QUALIFIED until its remaining guard lifecycle and corruption evidence is independently accepted.
- C4.4 child #252 remains OPEN / NOT QUALIFIED while implementation and exact-head tests are in progress.
- C5 #246 remains BLOCKED on full C4; C6 #247 remains BLOCKED on C1–C5; aggregate A4-C #224 remains DEFER / NOT ACCEPTED; A4-D #225 remains BLOCKED.

### C4.4 implementation candidate scope
Branch: `a4/a4-c4-buffer-guard-lifecycle-20261216`, based directly on the accepted #251 source head. The current candidate adds:
- immutable v1 16-byte leading and trailing canary patterns (hex-string serialization, no JSON precision loss);
- frame-relative initialization after descriptor materialization;
- checks at explicit block, if/else, while-body, root-scope and generic runtime-failure paths;
- separate non-returning ExitProcess failure routes, status 196 for leading and 197 for trailing mismatches;
- descriptor zero/reset/clear tracking so fallback checks only objects whose constructors actually ran;
- compiler-only test hooks gated behind `-EnableNativeBufferGuardTestIntrinsics`, requiring a direct local identifier and using its stable compiler symbol to select the exact guard offset;
- versioned `.native-buffer-guards.json` evidence sidecar bound to the exact image, text, ownership ledger, profile schema and independent verifier.

The new verifier independently reconstructs guard initialization, descriptor materialization order, both 64-bit comparisons, conditional failure targets, lexical cleanup, fallback activity checks, descriptor clearing, the exact ExitProcess IAT target and absence of payload loads/stores. The inherited C4.3 verifier continues to verify the real frame, descriptor, stack-probe, UNWIND_INFO, .pdata/.xdata and final PE boundaries.

### Explicit evidence limit
This child deliberately does not enable payload access, indexing, dereference, pointer arithmetic, native borrowing or payload initialization. Therefore it proves the descriptor points to the exact in-range planner payload start and proves no payload load/store was emitted; it does **not** claim an in-range payload-write experiment. The two actual mutation experiments target only the compiler-derived leading and trailing guard words. Guards remain software canaries, not memory isolation.

No C4.4 acceptance or parent C4 disposition change is made until the exact-head Windows workflow passes, actual positive and corruption executables produce their expected process exit codes, inherited suites pass, the complete artifact is downloaded, and independent hashes/PE/machine-code/control-flow evidence are inspected.
