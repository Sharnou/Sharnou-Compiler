# Sharnou Compiler

The repository contains the PowerShell/.NET Stage 0 native x64 bootstrap compiler. It emits AMD64 PE32+ images directly and does not invoke an external compiler, assembler, or linker.

## AI development governance - read first

Before any AI-assisted source generation, bug investigation, compiler repair, test modification, or Engine change, read [AI_START_HERE.md](AI_START_HERE.md). It defines the mandatory source-of-truth preflight and session-update process.

- [Master development plan and milestone map](Docs/AI-DEVELOPMENT-PLAN.md)
- [Latest AI session state and next action](Docs/AI-SESSION-STATE.md)
- [Known issue and blocker register](Docs/AI-ISSUE-REGISTER.md)
- [E.3.6.5–E.3.6.11 AMD64 reverse-engineering implementation blueprint](Docs/H4.0-E.3.6.5-to-E.3.6.11-Implementation-Blueprint.md)
- [E.3.6.5 current-release source eligibility boundary](Docs/H4.0-E.3.6.5-Current-Release-Source-Boundary.md)
- [E.3.6.5 machine-readable source eligibility decision](Docs/H4.0-E.3.6.5-Current-Release-Source-Boundary.json)
- [E.3.6.6 AMD64 catalog and processor applicability report](Docs/H4.0-E.3.6.6-AMD64-Catalog-and-Applicability.md)
- [E.3.6.6 machine-readable coverage catalog](Docs/H4.0-E.3.6.6-AMD64-Coverage-Catalog.json)
- [E.3.6.6 processor applicability record](Docs/H4.0-E.3.6.6-Processor-Applicability.json)
- [E.3.6.6 coverage taxonomy](Docs/H4.0-E.3.6.6-Coverage-Taxonomy.json)
- [E.3.6.6 excluded and unknown coverage ledger](Docs/H4.0-E.3.6.6-Excluded-and-Unknown-Coverage.csv)
- [E.3.6.6 instruction-form schema](Schemas/E3.6.6/amd64-instruction-form.schema.json)
- [E.3.6.6 processor-profile schema](Schemas/E3.6.6/amd64-processor-profile.schema.json)
- [E.3.6.6 validator/tests and Windows workflow](Tools/E3_6_6/catalog_contract.py)
- [E.3.6.6 tracking issue #141](https://github.com/Sharnou/Sharnou-Compiler/issues/141)
- [E.3.6.7 corpus release gate report](Docs/H4.0-E.3.6.7-Corpus-Release-Gate.md)
- [E.3.6.7 machine-readable corpus readiness](Docs/H4.0-E.3.6.7-Corpus-Readiness.json)
- [E.3.6.7 catalog-to-corpus coverage ledger](Docs/H4.0-E.3.6.7-Catalog-to-Corpus-Coverage.csv)
- [E.3.6.7 corpus release-gate schema](Schemas/E3.6.7/amd64-corpus-release-gate.schema.json)
- [E.3.6.7 tracking issue #142](https://github.com/Sharnou/Sharnou-Compiler/issues/142)
- [Persistent AI status issue #8](https://github.com/Sharnou/Sharnou-Compiler/issues/8)
- [Restore exact 83-case regression baseline - issue #9](https://github.com/Sharnou/Sharnou-Compiler/issues/9)
- [Milestone 7A Windows acceptance - issue #10](https://github.com/Sharnou/Sharnou-Compiler/issues/10)

The AI must read these files from the current branch before every new code-generation or repair session, then update the live state and issue tracker when the session finishes. This is a repository workflow rule; it is not a claim of unattended background monitoring.

## Long-term renderer direction

The accepted product target is a self-contained Sharnou compiler/runtime/IDE/engine stack capable of producing a complete high-performance 3D MMORPG, not merely opening a graphics window. The renderer roadmap covers procedural and imported 3D geometry, glTF/GLB scenes, KTX2 material textures, metallic-roughness PBR, normal/roughness/metallic/AO maps, directional/point/spot lighting, cascaded shadows, skeletal animation and blending, large environments and terrain, particles and atmospheric effects, HDR/post-processing, GPU instancing, and LOD.

The design choice is a purpose-built Sharnou language and toolchain, not a C++-compatible toolchain. Sharnou owns its compiler, linker, runtime, asset pipeline, shader integration, engine APIs, and IDE workflow. The initial rendering backend is Windows x64 with D3D11/DXGI. No MSVC, Clang, Visual Studio, external assembler, or external linker is part of the build chain. Each renderer capability requires native runtime tests and real visual/performance evidence before being marked complete.

See [Docs/Renderer-Roadmap-3D-MMORPG.md](Docs/Renderer-Roadmap-3D-MMORPG.md) for the complete architecture, subsystem details, implementation phases, acceptance gates, and definition of done.

## E.3.6.7 Corpus gate run

From the repository root with Python 3.12+:

    python -I -S Tests/E3_6_7/run_tests.py

This combined gate rechecks E.3.6.5/.6 and E.3.6.3-B/C regression suites. A successful result proves only that the current blocked corpus-release state is enforced; it does not create or freeze a corpus.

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

The current subset deliberately rejects chained comparisons, string comparisons, else-if shorthand, logical AND/OR operators, and return nested inside a control-flow block. Use nested if statements to express nested conditions.

## Native x64 lowering

The frontend emits comparison nodes. The backend evaluates the left operand, saves it to a temporary stack slot, evaluates the right operand, then emits:

- mov ecx,eax to preserve the right operand
- mov eax,[rbp-disp32] to restore the left operand
- cmp eax,ecx to set the arithmetic flags
- signed SETcc AL (SETL, SETG, SETLE, SETGE, SETE, or SETNE)
- movzx eax,al to normalize the result to 0 or 1

An if condition emits test eax,eax followed by a near JZ rel32 branch. An if/else also emits a near JMP rel32 around the else body. A while loop marks its condition label, emits the condition and JZ rel32 exit, emits the body, and branches back with JMP rel32. Label references use the existing code-fixup pass. The Windows x64 calling convention, 32-byte shadow store, frame pointer, and stack alignment are unchanged.

## Commands

Run from the repository root in 64-bit Windows PowerShell 5.1:

    .\Build.ps1
    .\Run.ps1
    .\Test.ps1
    .\Dev.ps1

Test.ps1 executes Tests\Test-Stage7A.ps1, which compiles and runs eight positive programs, checks twelve invalid programs for line/column diagnostics and absence of output executables, and inspects generated code for all six SETcc forms and the branch/loop instructions.

The PE verifier is Tools\SharnouPEVerify.ps1. It checks the AMD64 PE32+ headers, four-section layout, import descriptors, required system imports, relocation block, and dynamic .text section size.

## R2.6 AMD64 decoder-contract validation

The R2.6 contract parser, pinned schema v1.3.0-subset validator, and SHARNOU-JCS-1 canonicalizer use Python 3.12 or newer and the Python standard library only. Python 3.13 is supported. No pip/package installation, runtime download, or Sharnou compiler executable is required.

Run from the Sharnou-Compiler repository root:

    python --version
    python -I -S Tests/Test-R2.6.py

The isolated runner executes the integrated R2.6.2 parser/schema/JCS suite, R2.6.3 semantic suite, R2.6.3.5 CAN coverage audit and R2.6.4 fixture corpus. The exact PR-head Windows run [46924966227](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46924966227) passed 168/168 R2.6 tests, source encoding 5/5, repository scan 49/49 UTF-8/no-BOM, and Stage 7A 23/23. The R2.6.4 manifest binds all 99 validation-matrix rows to named executable tests and expected outcomes/reason codes. Ten byte vectors check normalized-record consistency only; they do not invoke or qualify a Sharnou decoder. This validator remains separate from the native Sharnou compiler.

## Baseline regression note

The Milestone 6 branch imported for this work did not contain the 83-case regression-suite sources or their fixture directories. The previously reported local Milestone 6 pass is retained as project history, but this branch must not claim those 83 cases were rerun until that suite is checked into the repository and executed. The Stage 7A workflow runs the new control-flow suite on a Windows runner.

## Toolchain boundary

The bootstrap is PowerShell/.NET and emits PE32+ output itself. No MSVC, Clang, Visual Studio, external assembler, external linker, compiler package, or download is used.

## Autonomous SharnouDevAgent roadmap

The requested autonomous development-agent architecture is documented in [Docs/SHARNOU-DEVAGENT-AUTONOMOUS-ARCHITECTURE.md](Docs/SHARNOU-DEVAGENT-AUTONOMOUS-ARCHITECTURE.md) and tracked in [issue #14](https://github.com/Sharnou/Sharnou-Compiler/issues/14). The existing native DevAgent prototype on draft PR #7 is a test orchestrator, not an AI source-generating agent. The roadmap requires a safe typed tool broker, local in-process model inference, durable knowledge/task memory, validated agent profiles, bounded repair transactions, static reverse engineering, and optional external-provider adapters. No autonomous source execution is enabled by this documentation change.

## R2.7.1 cross-artifact consistency audit

Run the R2.7.1 identity/fixture-exit audit from the repository root:

    python -I -S Tests/Test-R2.7.py

This separate runner requires Python 3.12+ and uses the standard library only. It does not alter or replace the R2.6 runner. R2.7.1 checks the current schema 1.3.0 identity and consumers, the 99-row matrix/manifest and 45 CAN mappings, the pinned iced-x86/Zydis/Zycore source identities, and the fixture process exit contract.

Fixture/validator process statuses are stable:
- 0: all requested validation stages passed.
- 1: record rejected by schema or semantic rules.
- 2: malformed input, parser failure or canonicalization failure.
- 3: validator internal error or unsupported required capability.
- 4: fixture expectation mismatch or fixture test-harness failure, including an unknown fixture ID.

The R2.7.1 candidate passed exact-head Windows run [46932818353](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46932818353) on `75766b8670830c7a8ee6abf1258492de6a9b6f54`: R2.6 170/170, R2.7.1 9/9, source encoding 5/5, repository scan 55/55 UTF-8/no-BOM, Stage 7A 23/23, all steps successful on Windows Server 2025 x64. The prior failed attempt [46932730105](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46932730105) is preserved. The documentation/status head `2d0ddcbf2af89751c9831de5c33666835d777645` passed [46933011040](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46933011040); the subsequent decision-record update is rechecked by its own exact-head workflow. This is validation tooling only; it does not build or execute a Sharnou decoder/compiler, and does not authorize decoder implementation, corpus freeze, PE verifier promotion, RE-5, or PR merge.



## E.3.6.5 no-contact GitHub source pivot

**User decision (2026-12-04): do not contact Intel or AMD for permission.** The former Intel/AMD request documents and routing record are retained as archival, unsent drafts and are marked **DO NOT SEND**.

The active path is:
- [AMD / ROCm GitHub source audit and no-contact plan](Docs/H4.0-E.3.6.5.6-AMD-ROCm-GitHub-Only-Source-Pivot.md)
- [Authority and engineering milestone tracker](Docs/H4.0-E.3.6.5-Authority-Reentry-Next-Milestones.md)

Key source distinction: `amd/aocl-utils` is the useful AMD-owned CPUID/CPU-feature code candidate; `amd/OPTIMA-Architecture` is an enterprise data-lakehouse architecture, not a CPU ISA source; `ROCm/amdgpu-isa-spec` documents AMD GPU ISA, not AMD64 x86 CPU ISA. Use only file-level license-verified material. No vendor permission request is to be sent.

The no-contact path supports CPUID/processor profiles and licensed implementation-differential testing, but does not establish normative architecture authority. E.3.6.7 remains 0 / NOT_FROZEN, Decoder A/B remain unauthorized under the existing normative milestone contract, and downstream integration remains blocked.


## E.3.6.5 GitHub source repository audit

See [GitHub source-repository audit: Intel SDM preview and AMD64/PPR discovery](Docs/H4.0-E.3.6.5.5-GitHub-Source-Repository-Audit.md). This is a discovery-only report: the Intel `intel/SDM` repository is a Version 92-based preview with documented completeness/accuracy gaps and no blanket data-processing license; the AMD GitHub repositories located are narrow implementation/reference projects, not a complete authoritative APM/PPR archive. No source payload was ingested and no normative gate was promoted.


## AMD / ROCm GitHub source audit

See [E.3.6.5.6 — AMD / ROCm GitHub Repository Audit and No-Contact Source Pivot](Docs/H4.0-E.3.6.5.6-AMD-ROCm-GitHub-Only-Source-Pivot.md) for repository identities, exact inspected commits, file-level licensing distinctions, CPU-versus-GPU ISA boundaries and the next no-contact milestones.

- [NC.1-A user-linked payload/compiler repository audit](Docs/H4.0-E.3.6.5.6.1-Linked-Payload-Repository-Audit.md)
- [NC.1-A machine-readable source and license ledger](Docs/H4.0-E.3.6.5.6.1-Linked-Payload-Repository-Audit.json)
- [NC.1 offline audit validator and tests](Tools/NC_1/linked_payload_audit.py)

- [NC.2 AOCL-Utils CPUID file-level license/dependency audit](Docs/H4.0-E.3.6.5.6.2-AOCL-Utils-CPUID-File-License-and-Dependency-Audit.md)
- [NC.2 AOCL-Utils CPUID source-boundary ledger](Docs/H4.0-E.3.6.5.6.2-AOCL-Utils-CPUID-Source-Boundary.json)
- [NC.2 CPUID boundary validator and tests](Tools/NC_2/aocl_cpuid_boundary.py)
- [NC.2 tracking issue #147](https://github.com/Sharnou/Sharnou-Compiler/issues/147)

## NC.3 — Sharnou-native AMD64 processor observation

- [NC.3 design](Docs/NC.3-Sharnou-Native-AMD64-Processor-Observation-Design.md)
- [NC.3 machine-readable contract](Docs/NC.3-Processor-Observation-Contract.json)
- [NC.3 tracking issue #149](https://github.com/Sharnou/Sharnou-Compiler/issues/149)

NC.3 is design-only. It specifies exact CPUID leaf/subleaf requests, atomic EAX/EBX/ECX/EDX results, separate CPUID-reported and OS-usable feature states, gated XGETBV/XCR0 checks, Windows processor-group/logical-processor snapshots, explicit outcomes, and mandatory REA licensing/provenance review. It does not implement or execute CPUID/XGETBV or qualify a native runtime.


## NC.3A — Processor observation contract validation

- [NC.3A contract schema](Schemas/NC3/processor-observation.schema.json)
- [NC.3A validator](Tools/NC_3A/contract_validator.py)
- [NC.3A adversarial tests](Tests/NC_3A/test_contract_validator.py)
- [NC.3A Windows qualification report](Docs/NC.3A-Contract-Schema-and-Adversarial-Validation.md)
- [NC.3A workflow](.github/workflows/nc3a-processor-contract.yml)

NC.3A passed 62/62 on Windows Server 2025, exact code/test/workflow head `54b1e164e3dbb7146a4ef41edd6e95c4ebf364a3`, run [47343719150](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47343719150). This is static contract and adversarial-test qualification only; it does not execute CPUID/XGETBV or change affinity. The only program permitted to be downloaded and installed on the user's PC is **Sharnou Engine.exe**. CI used the runtime already provisioned on its hosted runner and did not install packages.


## NC.3B — Native CPUID readiness review

- [NC.3B readiness audit](Docs/NC.3B-Native-CPUID-Readiness-Audit.md)
- [NC.3B machine-readable readiness decision](Docs/NC.3B-Readiness-Decision.json)
- [NC.3B tracking issue #151](https://github.com/Sharnou/Sharnou-Compiler/issues/151)
- [NC.3B draft implementation PR #152](https://github.com/Sharnou/Sharnou-Compiler/pull/152)

**Current decision: NO_GO_FOR_CPUID_EXECUTION.** Sharnou has literal machine-byte emission, native PE32+ build/verification and Windows runtime test infrastructure. NC.3B.1 passed the tested multi-page stack-probe case. NC.3B.2 passed the gated RBX save/clobber/restore fixture and native caller-sentinel test. Remaining blockers are Sharnou-generated .pdata/.xdata and OS unwind qualification, CPUID EBX capture-before-RBX-restore ordering, and the unfrozen four-register wire ABI. No CPUID or XGETBV instruction has been emitted or executed.

### NC.3B.1 — Win64 stack-probe correction

- [NC.3B.1 fix and Windows qualification report](Docs/NC.3B.1-Stack-Probe-Fix-and-Windows-Qualification.md)
- [Separate stack-probe test](Tests/Test-StackProbe.ps1)
- [Dedicated stack-probe workflow](.github/workflows/nc3b-stack-probe.yml)

Exact-head Windows run [47352333507](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47352333507) passed R2.6 170/170, R2.7 158/158, frozen Stage 7A 23/23, the separate NC.3B.1 test, and exact-head evidence binding for 124 inputs. DLL/host/ABI run [47352333682](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47352333682) passed 26/26, 33/33, 11/11, Stage 7A 23/23 and stack-probe 4/4. Tested large frame: 0x36A0 bytes; native output: 300.

The user's PC installation rule is unchanged: **Sharnou Engine.exe is the only program permitted to be downloaded and installed on the user's PC.** No C++, C++ wrappers, CMake, external toolchain, external helper, AOCL dependency or SimNow data was added. REA remains mandatory for every potential external code/data/documentation item.


### NC.3B exact-candidate contract regression

The NC.3B branch reran the complete NC.3A contract suite on the exact candidate head [2e303b5f27ca2da9a527b2a68dd23fbf015bebc1](https://github.com/Sharnou/Sharnou-Compiler/commit/2e303b5f27ca2da9a527b2a68dd23fbf015bebc1): Windows run [47354563013](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47354563013) passed NC.3A 62/62, R2.6 170/170, R2.7 158/158, Stage 7A 23/23, stack probe 4/4, and 124-input R2.7.10 evidence binding. Artifact 15851541082 (12,205 bytes; SHA-256 08bca1aad403d38e7a4060ffb524642a85821ec512c2632ce5323966f26b9fd1). This remains static NC.3A contract validation; no CPUID/XGETBV execution.


### NC.3B final candidate cross-gate

On exact candidate head 2e303b5f27ca2da9a527b2a68dd23fbf015bebc1, Windows run [47354563013](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47354563013) passed NC.3A 62/62, R2.6 170/170, R2.7 158/158, frozen Stage 7A 23/23, NC.3B.1 stack-probe 4/4, and 124-input exact-head evidence binding. Artifact 15851541082, 12,205 bytes; SHA-256 08bca1aad403d38e7a4060ffb524642a85821ec512c2632ce5323966f26b9fd1. The NC.3B CPUID decision remains NO-GO due to RBX preservation, unwind and wire-ABI blockers.


### NC.3B.2 — RBX nonvolatile save/restore and caller-sentinel qualification

- [NC.3B.2 RBX qualification report](Docs/NC.3B.2-RBX-Nonvolatile-Preservation-and-Windows-Qualification.md)
- Test harness: Tests/Test-RbxAbiPreservation.ps1
- Fixture: Examples/NC3B/RbxAbiProbe.sharnou

Both Windows workflows passed on exact code/test/workflow head 60dfda74a9efc0dec565a9ccf9f28a1e1d048b6e:
- [Compiler/NC.3A/R2.6/R2.7/Stage 7A/B.1/B.2 run 47357551459](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47357551459): NC.3A 62/62; R2.6 170/170; R2.7 158/158; Stage 7A 23/23; stack probe 4/4; RBX 12/12; exact-head evidence binding PASS for 124 tracked inputs.
- [DLL/host/ABI/B.1/B.2 run 47357551404](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47357551404): DLL profile 26/26; host invocation 33/33; String ABI 11/11; Stage 7A 23/23; stack probe 4/4; RBX 12/12.

The test-only compiler intrinsic is disabled by default. The generated DLL saved RBX, deliberately clobbered it, restored it from the same frame slot, and returned to a native caller that observed sentinel 0xA1B2C3D4E5F60718. This proves the bounded normal-return save/restore mechanism, not real CPUID output staging. The test caller thunk had its own dynamic unwind record; the Sharnou DLL did not gain .pdata/.xdata.

### NC.3B.3 — Win64 unwind metadata readiness

- [NC.3B.3 unwind design report](Docs/NC.3B.3-Win64-Unwind-Metadata-Readiness-Design.md)

Static design is complete; implementation is not started or qualified. The linker must emit sorted RUNTIME_FUNCTION entries in .pdata, UNWIND_INFO records in .xdata, and a PE Exception Directory. DynamicLibrary shared __runtime_fail is a code-range problem: its epilogue depends on whichever function's RBP is active, so the initial design calls for per-function failure epilogues inside non-overlapping function ranges. A Windows OS unwinder test using RtlLookupFunctionEntry / RtlVirtualUnwind remains required.

### NC.3B.4 — CPUID request/result wire ABI draft

- [Wire ABI design](Docs/NC.3B.4-CPUID-Request-Result-Wire-ABI-Design.md)
- [Machine-readable wire ABI draft](Docs/NC.3B.4-CPUID-Request-Result-Wire-ABI.json)

Proposed interface: two borrowed String spans using the existing four Win64 GP slots; exactly 8 request bytes (leaf EAX + subleaf ECX) and 16 response bytes (EAX/EBX/ECX/EDX, little-endian). It defines provisional validation statuses and caller-owned synchronous buffer lifetime. It is **PROPOSED / NOT FROZEN / NOT IMPLEMENTED**. The caller must provide mapped/readable/writable memory; canonical-address validation does not prove memory is mapped or writable.

**Remaining dependency order:** NC.3B.3 unwind implementation/OS qualification → NC.3B.4 wire ABI freeze and Engine-owned buffer lifetime → NC.3B.5 CPUID emitter fixture with execution disabled → NC.3B.6 exact-head GO/NO-GO. Only the GO decision can authorize actual CPUID execution.

Normative E.3.6.5 admission remains BLOCKED; E.3.6.6 BLOCKED; E.3.6.7 0 / NOT_FROZEN; Decoder A/B NOT AUTHORIZED; DPRB NOT RUN; E.3.6.11 NOT COMPLETE.
