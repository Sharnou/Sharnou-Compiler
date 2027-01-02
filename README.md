# Sharnou Compiler

The repository contains the PowerShell/.NET Stage 0 native x64 bootstrap compiler. It emits AMD64 PE32+ images directly and does not invoke an external compiler, assembler, or linker.

## AI development governance - read first

Before any AI-assisted source generation, bug investigation, compiler repair, test modification, or Engine change, read [AI_START_HERE.md](AI_START_HERE.md). It defines the mandatory source-of-truth preflight and session-update process.

- [Master development plan and milestone map](Docs/AI-DEVELOPMENT-PLAN.md)
- [Latest AI session state and next action](Docs/AI-SESSION-STATE.md)
- [Known issue and blocker register](Docs/AI-ISSUE-REGISTER.md)
- [Persistent AI status issue #8](https://github.com/Sharnou/Sharnou-Compiler/issues/8)
- [Restore exact 83-case regression baseline - issue #9](https://github.com/Sharnou/Sharnou-Compiler/issues/9)
- [Milestone 7A Windows acceptance - issue #10](https://github.com/Sharnou/Sharnou-Compiler/issues/10)

The AI must read these files from the current branch before every new code-generation or repair session, then update the live state and issue tracker when the session finishes. This is a repository workflow rule; it is not a claim of unattended background monitoring.

## Long-term renderer direction

The accepted product target is a self-contained Sharnou compiler/runtime/IDE/engine stack capable of producing a complete high-performance 3D MMORPG, not merely opening a graphics window. The renderer roadmap covers procedural and imported 3D geometry, glTF/GLB scenes, KTX2 material textures, metallic-roughness PBR, normal/roughness/metallic/AO maps, directional/point/spot lighting, cascaded shadows, skeletal animation and blending, large environments and terrain, particles and atmospheric effects, HDR/post-processing, GPU instancing, and LOD.

The design choice is a purpose-built Sharnou language and toolchain, not a C++-compatible toolchain. Sharnou owns its compiler, linker, runtime, asset pipeline, shader integration, engine APIs, and IDE workflow. The initial rendering backend is Windows x64 with D3D11/DXGI. No MSVC, Clang, Visual Studio, external assembler, or external linker is part of the build chain. Each renderer capability requires native runtime tests and real visual/performance evidence before being marked complete.

See [Docs/Renderer-Roadmap-3D-MMORPG.md](Docs/Renderer-Roadmap-3D-MMORPG.md) for the complete architecture, subsystem details, implementation phases, acceptance gates, and definition of done.

## Milestone 7A - Control flow

Stage 7A adds native if / else, while, and signed integer comparisons.

Supported comparison operators:

- < less than
- > greater than
- <= less than or equal
- >= greater than or equal
- == equal
- != not equal

A condition is an integer expression. Zero is false; any non-zero value is true. Comparisons produce normalized integer values 0 or 1.

Example:

    let index = 0;
    let total = 0;
    while (index < 5) {
        if (index == 2) {
            total = total + 10;
        } else {
            total = total + index;
        }
        index = index + 1;
    }
    print(total);

Blocks use lexical scopes. Variables declared inside an if, else, or while body are not visible outside that body. Each declaration still receives a unique stack slot in the function's existing stack-frame allocation.

The Stage 7A integer-control-flow subset did not include logical operators, loop-control statements, or nested returns. The isolated Milestone 7B candidate on this branch adds strict Boolean values and short-circuit logical operators, `break` / `continue`, and nested integer returns. Chained comparisons, string comparisons, else-if shorthand, and Boolean function parameters/returns at the Windows x64 ABI boundary remain unsupported and are rejected with source-located diagnostics.

## Native x64 lowering

The frontend emits comparison nodes. The backend evaluates the left operand, saves it to a temporary stack slot, evaluates the right operand, then emits:

- mov ecx,eax to preserve the right operand
- mov eax,[rbp-disp32] to restore the left operand
- cmp eax,ecx to set the arithmetic flags
- signed SETcc AL (SETL, SETG, SETLE, SETGE, SETE, or SETNE)
- movzx eax,al to normalize the result to 0 or 1

An if condition emits test eax,eax followed by a near JZ rel32 branch. An if/else also emits a near JMP rel32 around the else body. A while loop marks its condition label, emits the condition and JZ rel32 exit, emits the body, and branches back with JMP rel32. Label references use the existing code-fixup pass. The Windows x64 calling convention, 32-byte shadow store, frame pointer, and stack alignment are unchanged.

Milestone 7B Boolean values are stored and passed internally as normalized 32-bit 0/1 values. `!` uses TEST/SETZ/MOVZX. `&&` and `||` use near conditional branches to skip the right operand at runtime and normalize the result to 0/1. `break` branches to the innermost active loop exit; `continue` branches to that loop's condition header. Nested `return` expressions branch to one shared function epilogue, preserving the frame-pointer-based unwind-described prologue/epilogue.

## Commands

Run from the repository root in 64-bit Windows PowerShell 5.1:

    .\Build.ps1
    .\Run.ps1
    .\Test.ps1
    .\Dev.ps1

Test.ps1 executes `Tests\Test-Stage7A.ps1` and `Tests\Test-Stage7B.ps1`. Stage 7A has 23 checks (8 positive, 12 negative, 3 code-generation checks). Stage 7B has 39 checks (20 positive runtime, 15 negative diagnostic/ABI, 4 decoded rel32 branch-destination checks). Stage 7B's branch checks decode JZ/JNZ/JMP displacements from the actual emitted `.text` bytes and validate the instruction at each computed destination.

The PE verifier is Tools\SharnouPEVerify.ps1. It checks the AMD64 PE32+ headers, six-section layout including .pdata/.xdata unwind tables, exception-directory and runtime-function validation, import descriptors, required system imports, relocation block, and dynamic .text section size.

## Baseline regression note

The frozen M1-M6 83-case source and fixture payload is restored under Tests/BaselineM6 on the isolated baseline candidate branch. Its historical Stage 2 compatibility adjustment is applied only to a temporary test harness; archived scripts and fixtures remain unchanged. The default branch does not contain the candidate restoration until the B1/B2 review chain is integrated.

## Toolchain boundary

The bootstrap is PowerShell/.NET and emits PE32+ output itself. No MSVC, Clang, Visual Studio, external assembler, external linker, compiler package, or download is used.

## Autonomous SharnouDevAgent roadmap

The requested autonomous development-agent architecture is documented in [Docs/SHARNOU-DEVAGENT-AUTONOMOUS-ARCHITECTURE.md](Docs/SHARNOU-DEVAGENT-AUTONOMOUS-ARCHITECTURE.md) and tracked in [issue #14](https://github.com/Sharnou/Sharnou-Compiler/issues/14). The existing native DevAgent prototype on draft PR #7 is a test orchestrator, not an AI source-generating agent. The roadmap requires a safe typed tool broker, local in-process model inference, durable knowledge/task memory, validated agent profiles, bounded repair transactions, static reverse engineering, and optional external-provider adapters. No autonomous source execution is enabled by this documentation change.


## Windows x64 ABI and unwind candidate checks

The isolated ABI candidate uses a private leaf page-probe helper before the final fixed SUB RSP allocation and emits .pdata RUNTIME_FUNCTION records plus .xdata Version 1 UNWIND_INFO for frame-owning code ranges. The supported metadata describes UWOP_ALLOC_LARGE, UWOP_SET_FPREG and UWOP_PUSH_NONVOL RBP. The PE verifier checks the six-section layout, the complete exception directory, bounded non-overlapping function ranges, unwind opcodes, and stack-probe helper bytes.

Run the candidate Windows PowerShell 5.1 suites from the repository root:

    .\Tests\Test-StackProbe.ps1
    .\Tests\Test-RbxAbiPreservation.ps1
    .\Tests\Test-Win64AbiPlanner.ps1

The runtime suite checks 4/5/6/8/16 argument calls, rejects 17-parameter declarations, verifies RBX/RBP/RSI/RDI/R12-R15 preservation and live RSP alignment, and exercises higher-arity Windows API calls. The planner suite checks RCX/RDX/R8/R9, stack argument offsets, 32-byte shadow space, 16-byte call alignment, return classification and typed argument descriptors.

These checks do not claim Windows RtlLookupFunctionEntry/RtlVirtualUnwind qualification or a complete declarative imported-API signature-to-codegen pipeline.


## Milestone 7B candidate status

The isolated branch `milestone-7b-boolean-control-flow-20261223` is stacked on the B2 candidate at `b7838c649e867f8580b5b11f63af9d3828651be6`. Its 39-case suite is integrated into the cumulative Windows workflow with M1-M6 (83), stack-probe/unwind (6), runtime Win64 ABI (24), typed ABI planner (61), and Stage 7A (23), for a requested same-head total of 236 functional checks. This is candidate branch documentation only; do not infer owner acceptance, merge, promotion, or default-branch integration from the presence of the implementation or a workflow trigger.


## Current self-hosting compiler qualification status — 2026-12-31

The Stage 1 → Stage 2 11-module failure has a source-level bounded-buffer diagnosis: 269 functions exceeded the old 512-Int64 (256-function) x64 function-offset array. The branch fix expands this to 640 slots and adds an explicit two-slot bounds check. A 257-function reproducer is included in Stage8C2 tests. Five compiler engineering skills and an executable PowerShell harness are present in `Skills/` and `Tools/Invoke-CompilerSkills.ps1`.

These changes are not yet Windows-qualified. The latest four exact-head Windows Server 2022 runs were pending without assigned jobs. The self-hosted Stage3 native JIT and JIT-CACHE are still not implemented; `Compiler/JitRuntime.sharnou` remains fail-closed. Milestone 9A is **DEFER / NOT ACCEPTED**; PR #287 remains OPEN / DRAFT / UNMERGED. See `Docs/AI-SESSION-STATE.md` and `Docs/AI-ISSUE-REGISTER.md` for exact commit/run evidence and outstanding gates.

The Milestone 9A suite now explicitly checks that unsupported self-hosted Stage3 `--emit-mode=jit-cache --cache-dir` fails closed without writing a cache artifact. Positive Stage3 JIT/JIT-cache is still not implemented; overall status remains DEFER / NOT ACCEPTED.


## Current Milestone 9A / Stage3 JIT status — 2026-12-31

The current PR #287 candidate still does not implement self-hosted Stage3 native JIT or JIT-cache. `Compiler/JitRuntime.sharnou` remains error-901 fail-closed; `Stage1Compiler.exe`'s self-hosted CLI accepts AOT/JIT but not JIT-cache, and JIT exits 22 when it reaches the placeholder. The eight Win64 memory/protection/symbol/unwind APIs are not wired through the compiler's builtin, IR, codegen and import layers. The Milestone 9A tests still contain negative placeholder expectations. Stage0's PowerShell native JIT is not Stage3 native execution.

The four exact-head Windows runs on `734c61594fd9e08f08fa8cf5a85076296fc78651` are documented in `Docs/AI-SESSION-STATE.md`; all were still IN_PROGRESS at last inspection, and the two Stage 7A lane combined-suite steps had failed while their independent Stage 8B tests continued. These runs are not 4-of-4 SUCCESS and do not qualify a later documentation-bearing HEAD. Milestone 9A remains **DEFER / NOT ACCEPTED**; PR #287 remains OPEN / DRAFT / UNMERGED.

## Stage 8C-2 semantic/ABI repair status — 2027-01-01

PR #287 remains OPEN / DRAFT / UNMERGED. The 11-module Stage1 -> Stage2 rejection was traced to UInt64 being excluded from the self-hosted Sema numeric/type-layout domain and to signed Win64 API parameter mappings for unsigned SIZE_T/DWORD declarations. The same branch now corrects those mappings, adds the missing Stage0 process-API builtin registrations, uses ABI-exact UInt8 buffers/scalar UInt32 output in the cache-child launcher, and updates the RtlAddFunctionTable ABI test oracle. Compiler-pass order and headless/no-editor coupling checks are now part of the five-skill gate.

These are source corrections, not acceptance evidence. The final documentation-bearing HEAD still requires all four exact-head Windows Server 2022 workflows to succeed with zero failed steps and independent PE/JIT/cache/bootstrap artifact review. Stage0's legacy host still performs some semantic/ownership checks during AST construction; a fully separate Stage0 AST Sema pass remains a documented limitation. Stage3 native JIT/JIT-cache positive execution, CACHE_MISS/CACHE_HIT and tamper rejection remain unqualified. Overall disposition: **DEFER / NOT ACCEPTED**. See `Docs/AI-DEVELOPMENT-PLAN.md`, `Docs/AI-SESSION-STATE.md`, `Docs/AI-ISSUE-REGISTER.md` and Issue #8 for the evidence and remaining gates.


### Stage3 JIT implementation clarification — 2027-01-01

The current PR #287 source does include the native Stage3 JIT path (`Stage9AJitExecuteNative`, Win64 memory/protection/import/unwind operations and `sh_jit_invoke`) and Stage1's content-addressed `--emit-mode=jit-cache --cache-dir` path (source/compiler/target identity, PE+manifest verification, CACHE_MISS/CACHE_HIT, cached child execution and tamper rejection). `Tests/Test-Milestone9A.ps1` includes positive/negative runtime and standalone Game AOT checks. These implementations are present but remain **unqualified** until all four exact-head Windows Server 2022 workflows pass and the produced PE/JIT/cache/bootstrap artifacts are independently audited. Do not confuse historical pre-implementation status entries above with the current source, and do not treat source presence as acceptance.


### Final source delta before documentation snapshot — 2027-01-01

The Stage1 cache-directory path now passes a null-terminated UInt8 buffer to CreateDirectoryA, matching the Win64 pointer ABI. The five-skill gate checks Stage0/Stage1 pass order and headless compiler-pass boundaries; Stage0's game-window API emitters generate target-game code and are not editor/UI state. The source candidate before this documentation snapshot was `fadb1783b430aaa3f65f6a3becaf97aa0faf9bb7`. The final documentation-bearing HEAD must receive four fresh Windows Server 2022 SUCCESS runs with zero failed steps and independent PE/JIT/cache/bootstrap artifact audit. Disposition remains DEFER / NOT ACCEPTED.
 
## Milestone 9B shader compiler candidate — 2027-01-02

PR #287 on stage8c2-selfhost-bootstrap-20261229 adds the twelfth self-hosted ShaderCompiler module, Stage0 D3DCompile/DXBC and DXC host integration, SPIR-V 1.3 stage proof modules, HLSL constant-buffer layout calculation, a D3D11 WARP constant-buffer allocation test, and Windows CI coverage. The vertex, pixel and compute HLSL examples are aligned with the corresponding SPIR-V proof-module behavior. The Stage0 Reflection.Emit host was updated for the PowerShell 7/.NET assembly API.

This is a candidate implementation, not an accepted general-purpose shader compiler. HLSL/SPIR-V output currently selects canonical vertex/pixel/compute templates; arbitrary ShaderModule operations, interface declarations, CBuffer records and resource graphs are not yet lowered dynamically. Stage3 CBuffer test metadata does not yet carry actual field/type names, and the WARP test does not execute a complete shader pipeline. DXIL and all generated native artifacts require final Windows runner evidence.

Milestone 9B disposition: DEFER / NOT ACCEPTED pending general typed-IR lowering, full Stage0/Stage3 reflection parity, final documentation-bearing 4/4 Windows Server 2022 workflow success and independent raw-artifact audit. PR #287 remains open/draft for owner review.


## Milestone 9B current engineering boundary — 2027-01-02

PR #287 on `stage8c2-selfhost-bootstrap-20261229` now contains the `@shader(stage = ..., entry = "...")` lexer/parser/Sema path, typed SSA append/validation helpers, a source-AST CBuffer reflection path, and the corrected Stage8C2 annotation-position negative test. No new branch or PR was created.

Stage0 and Stage3 source-derived CBuffer metadata is **partially implemented** through `Compiler/ShaderSourceReflection.sharnou`: it parses the source, runs Sema/layout, and serializes names, source and HLSL type strings, offsets, sizes, source-layout data, padding and aligned size. The self-hosted mapping now maps `Integer`/`Int32` to HLSL `int` and `UInt32` to `uint`. The current reflection backend remains restricted to one struct per file and scalar 32-bit `Integer`, `Int32`, `UInt32`, and `Boolean` fields. Fixed arrays with 16-byte strides, vectors, matrices and broader layout parity are not yet proven; this work is not complete.

Three major shader requirements remain unimplemented: annotated function bodies are not lowered from AST to typed `ShaderOperation` records; `ShShaderEmitHlsl` still uses fixed stage templates and `ShShaderDecodeSpirvBase64` still selects fixed proof modules; and the WARP test still creates only a constant-buffer object rather than executing a VS+PS render/readback and CS UAV dispatch/readback. Stage0's real `d3dcompiler_47.dll!D3DCompile` host compiles supplied HLSL to authentic DXBC; this is not general ShaderModule record lowering. DXC output requires both `dxc.exe` and `dxcompiler.dll`; otherwise report `DXC_UNAVAILABLE`. Never synthesize DXBC or DXIL.

The latest pre-documentation source checkpoint is `468d0d3fc50bba57fb8e845b04f4d2f5c03d6d22`. Its four Windows Server 2022 push/PR workflows were pending without assigned jobs at last poll: push Stage7A `53322486630`, push M6 `53322486720`, PR Stage7A `53322493261`, PR M6 `53322493258`. Earlier raw logs from a different source checkpoint exposed the Stage8C2 exit-code mismatch and a Stage3 JIT-cache child that exited 1 despite a cache PE byte-identical to Stage3 AOT; the test oracle was repaired, while the JIT-cache child runtime failure remains unresolved. None of the previous runs qualifies a later final documentation-bearing HEAD.

Milestone 9B remains **DEFER / NOT ACCEPTED**. The four final-head Windows workflows must pass with zero failed steps, and PE/JIT/cache/bootstrap/shader/WARP artifacts must be independently audited. PR #287 remains OPEN / DRAFT / UNMERGED; no default-branch promotion is implied.
