# NC.3 — Sharnou-Native AMD64 Processor Observation System

**Date:** 2026-12-04 (Africa/Cairo)  
**Status:** DESIGN_ONLY / REPOSITORY PRESENT / STATIC REVIEWED  
**Tracking:** [Issue #149](https://github.com/Sharnou/Sharnou-Compiler/issues/149)  
**Related source audit:** NC.1 / NC.2; AOCL-Utils CPUID source-boundary audit  
**Implementation status:** NOT IMPLEMENTED  
**Windows runtime qualification:** NOT RUN

## 1. Purpose and non-goals

NC.3 defines a Sharnou-owned observation layer for identifying the executing AMD64 processor and collecting raw CPUID data per Windows logical processor. It is an observation/capability layer, not an instruction decoder, ISA manual, or normative instruction-semantics source.

The system must distinguish:
- what the processor reports through CPUID;
- what the operating system has enabled for the current execution context;
- what the observer could not determine because an operation was unsupported, unavailable, failed, or not attempted.

**It must never infer that a CPUID feature bit alone proves that the OS has enabled the associated extended register state.** Nor may an AOCL feature profile be promoted into an AMD64 instruction specification or E.3.6.7 corpus.

## 2. Binding user constraints

1. Sharnou-native implementation only. Use Sharnou language/compiler/runtime and its own PE32+ backend/linker.
2. No C++ wrappers, C++ implementation path, CMake files, or CMake dependency.
3. The **only program permitted to be downloaded and installed on the user's PC is `Sharnou Engine.exe`**. No other standalone program, tool, installer, compiler, assembler, linker, CPU utility, SDK, package manager, driver, runtime, or third-party executable may be downloaded or installed on that PC. Required Sharnou capabilities must ship inside or be delivered by the Sharnou Engine product itself. Windows system APIs already supplied by the supported Windows installation are allowed after import-table and OS-version checks. GitHub-hosted CI may use runtimes already provisioned on its disposable runner, but must not install packages or bootstrap a toolchain and must not require those runtimes on the user's PC.
4. No Intel/AMD contact.
5. The Sharnou Reverse Engineering Audit (REA) is mandatory before any external code, dataset, profile, specification extract, or generated artifact is copied, adapted, or redistributed. Record exact origin, immutable revision, file path, file/blob hash and size, copyright holder, complete applicable license/notice, attribution and redistribution conditions, exclusions, and review decision. A repository-level license is not assumed to cover every file.
6. No AOCL SimNow mock data is admitted. It remains quarantined until REA independently establishes provenance and licensing.
7. Do not copy external source merely because it is licensed. NC.3 can be implemented independently in Sharnou; the AOCL files remain optional reference material, not a required dependency.
8. No third-party program is downloaded or run by the user. CI may use only the already-provisioned Windows runner and explicitly approved built-in platform capabilities; no package installation or toolchain bootstrap.

## 3. Observation model

### 3.1 Exact CPUID request

Each request is a pair of unsigned 32-bit values:

- `leaf_eax`: exact value loaded into EAX;
- `subleaf_ecx`: exact value loaded into ECX.

The adapter must not normalize, rewrite, mask, or silently replace either value. This explicitly prevents the AOCL Windows-path defect found in NC.2, where some calls use a leaf-only helper and lose a nonzero ECX subleaf.

A successful query returns one indivisible four-register tuple:
- EAX
- EBX
- ECX
- EDX

The four registers must be captured from the same CPUID execution on the same logical processor. A partial register tuple is not a successful result. Preserve the requested input pair beside the output tuple.

### 3.2 Leaf bounds and subleaf semantics

Before issuing requests, the observer obtains the maximum basic leaf using CPUID leaf 0 and the maximum extended leaf using CPUID leaf 80000000h. Requests outside the applicable reported range return `UNSUPPORTED_LEAF` without executing the out-of-range request.

Subleaf validity is leaf-specific. The observer must not assume every leaf uses ECX as a subleaf, nor that all nonzero subleafs are valid. A result may be labelled `UNSUPPORTED_SUBLEAF` only when a reviewed leaf-specific termination/bounds rule proves it. Otherwise preserve the raw successful tuple and mark subleaf interpretation `UNCLASSIFIED`. Never manufacture a zero tuple to represent unsupported data.

The maximum-leaf discovery result is itself stored as a normal raw observation. Hypervisor/virtual-machine CPUID masking is expected; report observed values, not presumed physical silicon identity.

### 3.3 Query result envelope

Every operation returns:
- operation kind;
- requested leaf/subleaf where applicable;
- status;
- four registers only when status is `SUCCESS`;
- logical-processor identity;
- timestamp/monotonic sequence identifier;
- optional platform error code and diagnostic category;
- source/provenance identifiers for every derived interpretation.

Status enum:
- `SUCCESS`: complete result captured.
- `UNSUPPORTED_LEAF`: leaf exceeds the processor-reported applicable maximum.
- `UNSUPPORTED_SUBLEAF`: a leaf-specific rule establishes the requested subleaf is not implemented.
- `UNAVAILABLE`: platform/context prevents the operation (for example, required API or processor context unavailable).
- `FAILED`: operation attempted but failed or returned an invalid platform result.
- `NOT_ATTEMPTED`: intentionally skipped because a prerequisite was absent or policy forbids the operation.
- `TOPOLOGY_CHANGED`: processor topology changed during a multi-processor snapshot; retain completed per-processor records and mark the aggregate unstable.

A zero register tuple is valid only if the CPUID instruction actually returned four zeros with status SUCCESS.

## 4. Feature-state model

Feature state is two-dimensional. Do not collapse the following into a single Boolean.

### 4.1 CPUID_REPORTED

`CPUID_REPORTED` is one of:
- `YES`: the exact, provenance-mapped CPUID bit was set in a successful query;
- `NO`: the exact bit was clear in a successful query;
- `UNKNOWN`: query unavailable/failed, mapping not reviewed, or required leaf/subleaf not collected.

This field reports processor/virtual-CPU advertisement only.

### 4.2 OS_USABLE

`OS_USABLE` is one of:
- `YES`: all documented processor-state and OS-enablement prerequisites for this feature are positively verified in the current execution context;
- `NO`: at least one required prerequisite is positively absent;
- `UNKNOWN`: one or more prerequisites could not be established;
- `NOT_APPLICABLE`: the feature has no additional OS-managed state requirement under its reviewed feature definition.

The feature record must include the complete prerequisite expression and evidence references. Do not infer `YES` from the name of an upstream field such as AOCL's `usable`.

### 4.3 XGETBV / XCR0 gate

The observer may execute XGETBV with ECX=0 only after a successful CPUID.1 result positively reports:
- XSAVE: CPUID.1:ECX[26] = 1;
- OSXSAVE: CPUID.1:ECX[27] = 1.

If either prerequisite is absent, XGETBV is `NOT_ATTEMPTED`; do not execute it speculatively. If the prerequisite query failed, XGETBV is also `NOT_ATTEMPTED`, and OS usability remains UNKNOWN.

On success, record the exact XCR0 64-bit value and the logical processor on which it was observed. XCR0 is not a global machine invariant: sample it in the same processor-affinity context as the CPUID observations and retain per-logical-processor provenance.

Feature-specific state requirements are data, not hard-coded assumptions scattered through code. For example:
- AVX family use requires XCR0 XMM and YMM state bits (1 and 2) in addition to the applicable CPUID feature bits and OSXSAVE.
- AVX-512 state use requires the applicable XCR0 XMM/YMM/opmask/ZMM state bits (1, 2, 5, 6, 7) plus the feature's own CPUID advertisement.
- AMX and future stateful features require their complete architecture and OS permission requirements. XCR0 alone is not enough where the OS requires a separate per-thread permission/enablement API. Until that OS-specific prerequisite is implemented and verified, `OS_USABLE=UNKNOWN`.

These examples are design anchors, not a complete feature map or normative instruction catalogue. Every feature mapping requires independent provenance and REA review.

## 5. Windows processor-group and logical-processor behavior

### 5.1 Identity

The unit of observation is a **logical processor**, identified by the pair:
- Windows processor group;
- group-relative logical processor number.

Do not call this pair a physical-core identity. A physical core may expose multiple SMT logical processors. Package/core/die/NUMA relationships are separate topology metadata and must be obtained from a reviewed OS topology API, not inferred from processor numbering.

### 5.2 Enumeration

Use group-aware Windows APIs:
- `GetActiveProcessorGroupCount`;
- `GetActiveProcessorCount(group)`;
- `GetCurrentProcessorNumberEx`;
- `SetThreadGroupAffinity` and `GetThreadGroupAffinity` for controlled affinity;
- `GetLogicalProcessorInformationEx` for topology relationships when required.

Check the actual supported Windows version and import table before using APIs. A missing API is `UNAVAILABLE`, not a reason to download a compatibility runtime or third-party utility.

### 5.3 Per-logical-processor snapshot procedure

For each enumerated (group, number):
1. Capture the initial topology generation/snapshot and target identity.
2. Save the calling thread's prior group affinity.
3. Set affinity to exactly the target logical processor using the group-aware API.
4. Confirm the current processor identity with `GetCurrentProcessorNumberEx`; if it does not match, record FAILED and do not attribute any CPUID data to the target.
5. Execute CPUID requests and any gated XGETBV observation while affinity is held.
6. Confirm current processor identity again.
7. Restore the exact previous affinity in a guaranteed cleanup path.
8. Record restoration failure separately; never hide it behind a successful CPUID record.
9. Recheck topology. If processor count/group topology changed, mark aggregate `TOPOLOGY_CHANGED` and retain per-processor results with their individual statuses.

Affinity is a scheduling constraint, not a hardware isolation primitive. The design must not assume a thread cannot be interrupted or that a virtual machine cannot migrate its vCPU. CPUID results are observations of the logical processor context as presented by the OS/hypervisor.

### 5.4 Consistency

The aggregate snapshot records:
- start/end monotonic timestamps;
- group count and active processor counts observed before and after;
- expected logical processor identities;
- successful, unavailable, failed and skipped counts;
- whether every target was sampled and affinity restored;
- whether topology changed;
- whether the snapshot is complete, partial or unstable.

A snapshot that spans a topology change is not silently reported as a single uniform machine profile. Preserve per-processor differences; do not reduce to the union of features and call it safe for every thread.

## 6. Failure semantics and fail-closed rules

- Unsupported leaf/subleaf is not the same as API unavailable.
- API unavailable is not the same as query failed.
- Failed query is not a valid all-zero register response.
- Missing XGETBV prerequisites produce NOT_ATTEMPTED, not NO.
- Missing OS permission evidence produces OS_USABLE UNKNOWN, not YES.
- If affinity cannot be set or restored, the record and aggregate must expose that failure.
- If the current processor identity differs from the requested identity, discard target attribution and mark the observation failed.
- If feature-bit-to-feature-name mapping lacks source/revision/bit provenance, preserve raw register data but do not derive a named feature.
- Unknown vendor, family, model, stepping, hypervisor or future leaf values must remain representable without clamping to a false known family.

## 7. REA copyright, license and provenance controls

REA is the mandatory evidence gate for all external materials considered by NC.3 and later NC milestones. For every external source/data artifact, record:
1. origin repository/publisher and immutable URL;
2. exact commit/release/revision and retrieval date;
3. path, byte size, Git blob identity and raw SHA-256 where a byte payload is lawfully available;
4. copyright holder and exact copyright notice;
5. exact license identifier and the full applicable license text;
6. file-level SPDX/header notices and any separate third-party notices;
7. redistribution, attribution, source-retention, binary-notice, patent, endorsement and modification conditions;
8. whether the item is source code, documentation, generated output, test fixture, profile data or binary;
9. intended use (read-only research, independent implementation, copied/adapted source, or redistribution);
10. reviewer decision and exclusions.

A root LICENSE or README statement does not override a file-specific license. A license grant for source code does not automatically grant rights to data fixtures, trademarks, manuals, binary payloads, or unrelated submodules. Where rights/provenance are uncertain, mark QUARANTINED / NOT_ADMITTED and do not copy, parse into a derived corpus, or redistribute the item.

For BSD-3-Clause files, preserve the complete copyright notice, conditions and disclaimer in source redistributions; reproduce them in binary redistribution documentation/materials; and do not use contributor names to endorse/promote without specific prior written permission. This records the license conditions identified in NC.2; it is not legal advice.

NC.3 does not require importing AOCL source. If an AOCL file is later considered, rerun REA against the exact pinned file and dependency closure before any copy/adaptation. Keep C++ wrappers, CMake, generated aggregates with unverified generator provenance, and SimNow mock data excluded.

## 8. Sharnou-native implementation boundary

The eventual implementation is a Sharnou module/API and Sharnou-generated AMD64 code. Platform calls may use Windows system DLL exports only when:
- the API is documented and supported on the target Windows version;
- exact import name/ordinal and calling convention are verified against the actual PE import table;
- parameter/structure layouts and alignment are explicitly modelled;
- failure and cleanup paths are tested;
- no external runtime or helper executable is required.

The CPUID and XGETBV instruction adapters must be implemented in the Sharnou backend or a Sharnou-owned native instruction-emission path. No C/C++ translation unit, C++ wrapper, CMake project, external assembler, external linker, or external compiler is permitted.

No API names or import declarations in this design constitute proof that the current Sharnou compiler can emit or call them correctly. That requires a separate import-table/ABI implementation audit and exact-head Windows qualification.

## 9. Proposed implementation sequence after design review

- **NC.3A — Contract schema and validator:** freeze request/result/status/feature/topology record shapes; adversarial tests for invalid states and false success. NC.3A is schema/contract validation only; it must not execute CPUID/XGETBV or change processor affinity.
- **NC.3B — Sharnou CPUID leaf/subleaf primitive:** preserve EAX and ECX exactly and capture four outputs; positive and negative tests including nonzero subleaf.
- **NC.3C — Maximum-leaf and per-leaf subleaf policy:** bounds and unknown-leaf behavior; no unreviewed feature names.
- **NC.3D — XGETBV/XCR0 state observation:** gate XGETBV; record raw XCR0; feature-specific OS usability evaluation.
- **NC.3E — Windows processor-group enumeration and affinity:** per-logical-processor collection, affinity restoration, topology-change handling.
- **NC.3F — Processor identity/profile derivation:** vendor/family/model/stepping, hypervisor disclosure, raw observations and provenance-linked feature mappings.
- **NC.3G — Exact-head Windows qualification:** Sharnou-native runtime tests, import-table verification, affinity/cleanup/error tests, and multi-group coverage where available.

NC.3A uses the Python standard library only on a pre-provisioned GitHub Windows runner; it does not ask the user to download or install Python or any other helper. The sole permitted user-PC downloaded/installed program is `Sharnou Engine.exe`. Each implementation phase needs a separate scope review and exact-head Windows evidence. Design approval does not authorize source import, normative decoder work, corpus freeze, DPRB, or E.3.6.11.

## 10. Authoritative design references and scope boundaries

- AMD64 Architecture Programmer's Manual, Vol. 1, Rev. 3.24 (August 2025): CPUID input/output semantics and application-level feature discovery. Public reference: https://docs.amd.com/api/khub/documents/68GKiN0gMEd6bMddsmhPwg/content
- AMD64 Architecture Programmer's Manual, Vol. 3, Rev. 3.37 (July 2025): instruction/feature-bit cross-reference. Public reference: https://docs.amd.com/api/khub/documents/j44LvPXzuuXgM0WyHKQfeQ/content
- Microsoft Learn, Processor Groups: group-relative logical processor identity and Windows group scheduling behavior: https://learn.microsoft.com/en-us/windows/win32/procthread/processor-groups
- Microsoft Learn, GetActiveProcessorGroupCount: https://learn.microsoft.com/en-us/windows/win32/api/winbase/nf-winbase-getactiveprocessorgroupcount
- Microsoft Learn, GetActiveProcessorCount: https://learn.microsoft.com/en-us/windows/win32/api/winbase/nf-winbase-getactiveprocessorcount

These references are used to ground the observation contract. They do not authorize copying their text into a product or establish the complete processor instruction specification. REA must separately record copyright/terms before any material is copied or redistributed.

## 11. NC.3 exit criteria

NC.3 design is ready for review when:
- the JSON contract matches this document;
- all statuses and feature-state distinctions are explicit;
- the leaf/subleaf and four-register requirements are unambiguous;
- XGETBV gating and feature-specific XCR0/OS permission rules fail closed;
- group-aware per-logical-processor snapshot and affinity restoration are defined;
- REA, no-C++/no-CMake/no-external-program and no-vendor-contact constraints are encoded;
- the implementation remains NOT AUTHORIZED until the design is accepted and a separate implementation target is opened.

**Current conclusion:** NC.3 is a design artifact only. No CPUID instruction was executed, no XGETBV/XCR0 value was read, no affinity was changed, no processor profile was generated, no external program was downloaded/installed, and no source was copied into Sharnou.
