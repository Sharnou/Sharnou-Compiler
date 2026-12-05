# Sharnou Compiler

The repository contains the PowerShell/.NET Stage 0 native x64 bootstrap compiler. It emits AMD64 PE32+ images directly and does not invoke an external compiler, assembler, or linker.

## AI development governance - read first

Before any AI-assisted source generation, bug investigation, compiler repair, test modification, or Engine change, read [AI_START_HERE.md](AI_START_HERE.md). It defines the mandatory source-of-truth preflight and session-update process.

- [Master development plan and milestone map](Docs/AI-DEVELOPMENT-PLAN.md)
- [NC.3B.4C.2–4G Windows x64 SEH implementation and qualification roadmap](Docs/NC.3B.4C.2-to-4G-Windows-SEH-Implementation-Roadmap.md)
- [Latest AI session state and next action](Docs/AI-SESSION-STATE.md)
- [Known issue and blocker register](Docs/AI-ISSUE-REGISTER.md)
- [NC.3B.4C.2A native personality HandlerRVA implementation and acceptance](Docs/NC.3B.4C.2A-Native-Personality-HandlerRVA.md)
- [NC.3B.4C.2 through 4G SEH implementation roadmap](Docs/NC.3B.4C.2-to-4G-Windows-SEH-Implementation-Roadmap.md)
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

## Internal Windows x64 pointer parameter ABI (C3.2.2-B.1 candidate)

The B.1 implementation candidate adds an explicit `pointer` parameter/local type, distinct from `int` and `string`. Pointer values are opaque 64-bit values occupying one Windows x64 GP argument slot (RCX, RDX, R8 or R9). String remains a 64-bit data pointer plus a 32-bit byte length and occupies two consecutive GP slots; Integer remains 32-bit and occupies one slot. Legacy untyped parameters continue to mean Integer.

The current bounded pointer surface contains `sh_string_data(string)` (opaque pointer production) and `sh_pointer_equal(pointer, pointer)` (full-width equality). Implicit pointer/integer/string conversions, pointer printing and pointer returns are rejected. General pointer arithmetic, dereference, ownership/lifetime semantics, stack-passed arguments and public C ABI are not part of B.1.

B.1 has its dedicated Windows qualification harness at `Tests/Test-NC3B4C322B1PointerAbi.ps1`. It checks actual Sharnou-generated PE execution, high-32-bit pointer preservation, all four GP slots, mixed Pointer/String/Integer parameter layouts, invalid conversions, and the unchanged String ABI / Stage 7A regression suites. The high-half assertion intrinsic is available only with `-EnableInternalAbiTestIntrinsics`. This is an implementation candidate until both exact-head Windows Server 2025 AMD64 push and PR evidence sets pass and are independently inspected.

See [B.1 pointer ABI specification](Docs/NC.3B.4C.3.2.2-B.1-Pointer-Parameter-ABI.md) and [C3.2.2-B callback/helper specification](Docs/NC.3B.4C.3.2.2-B-Nonleaf-Callback-Helper-ABI.md). B.1 does not implement the nonleaf callback/helper and does not authorize C3.2.2-C.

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

**Current decision: NO_GO_FOR_CPUID_EXECUTION.** Sharnou has literal machine-byte emission, native PE32+ build/verification and Windows runtime test infrastructure. NC.3B.1 repaired the page-probe prologue and passed exact-head Windows tests. The remaining blockers are RBX preservation, Windows x64 unwind/exception strategy, and the four-register request/result buffer ABI. No CPUID or XGETBV instruction has been emitted or executed.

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


## NC.3B.4 — Windows x64 structured exception handling

The 4A–4G architecture, implementation sequence, Windows qualification requirements and live status are recorded in [the NC.3B.4C.2–4G Windows SEH roadmap](Docs/NC.3B.4C.2-to-4G-Windows-SEH-Implementation-Roadmap.md). C1 (#172), C2A (#181), C2B.1 (#184) and C2B.2 (#185) have each passed their independent exact-head Windows qualification gates. C2B aggregate #182 is COMPLETE / QUALIFIED. C2B.2 qualified exact head is `e124473d9d7402dd977ce30bf5192c56f3125cbd`; its push and pull-request Windows runs both completed SUCCESS with 34/34 steps, zero failed/skipped steps, and 15 PASS / 0 FAIL C2B.2 assertions. Predecessor PRs remain OPEN / DRAFT / UNMERGED.

C2C [issue #173](https://github.com/Sharnou/Sharnou-Compiler/issues/173) is COMPLETE / EXACT-HEAD WINDOWS-QUALIFIED on `2035d416bc5997175ad9a6f126fd1832d0db5dd9`. Push [47517434501](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47517434501) and pull_request [47517439013](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47517439013) both passed 36/36 steps, zero failures/skips. C2C proves actual HandlerRVA entry and both MOV and RET single-step events for single and recursive frames. C2C PR #189 remains OPEN / DRAFT / UNMERGED.


## Native Windows x64 SEH implementation status

C1, C2A, C2B.1 and C2B.2 are independently exact-head Windows-qualified. C2B.2 source/workflow SHA: `e124473d9d7402dd977ce30bf5192c56f3125cbd`. Its two Windows Server 2025 AMD64 runs (#47484592346 push, #47484596248 pull_request) both completed SUCCESS with 34/34 successful steps and zero failures/skips; each emitted 15 PASS / 0 FAIL C2B.2 assertions. See issue #185 for artifact and evidence digest records.

The next executable milestone is [NC.3B.4C.3.0 — Windows API and PE Import Admission (#190)](https://github.com/Sharnou/Sharnou-Compiler/pull/190), based directly on qualified C2C head `2035d416bc5997175ad9a6f126fd1832d0db5dd9`. C3.0 is not yet Windows-qualified. It must prove the exact SDK declaration contract, the final raw PE `KERNEL32.dll!RtlUnwindEx` import and callsite, and the live loader-resolved IAT target while preserving the already-qualified RaiseException profile and the default import-free profile. Its corrected parser validates all SDK declaration occurrences, permitting only the typed `PUNWIND_HISTORY_TABLE` form and the ABI-equivalent `PVOID` spelling for the last pointer argument, requiring a typed occurrence and exact agreement of the first five parameters. Both Windows Server 2025 AMD64 exact-head push and PR gates must pass on the same final commit; both artifacts then require independent inspection and SHA-256 verification. C3.1 catch selection (#191) remains blocked until C3.0 passes; C3.2 OS-mediated transfer (#192) remains blocked until C3.0 and C3.1 pass. Cleanup and CPUID/XGETBV remain outside these gates.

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
