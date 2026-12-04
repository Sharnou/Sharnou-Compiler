# NC.3B.3F — Exact-Head Unwind Integration, Regression, and Acceptance Gate

**Status:** IMPLEMENTED / EXACT-HEAD WINDOWS INTEGRATION ACCEPTANCE PASS / REVIEW PENDING  
**Parent:** NC.3B.3E Windows OS function-table and virtual-unwind qualification  
**Qualified predecessor head:** `76ffbd504979286e2460ac45b76740447d67a874`  
**Purpose:** close NC.3B.3A–3E as one evidence-bound native PE unwind capability.

## 1. Scope

NC.3B.3F is the final integration gate for the NC.3B.3 unwind workstream. It does not implement the earlier encoder/linker/verifier and does not replace their test reports. It orchestrates their exact-head outputs, reruns inherited compiler regressions, verifies provenance, and produces one deterministic acceptance artifact.

Completion means that Sharnou-generated AMD64 PE32+ nonleaf functions carry correct version-1 unwind metadata, the independent parser validates the bytes, and Windows OS APIs successfully locate and virtually unwind controlled states for every admitted code shape.

Completion does not authorize CPUID/XGETBV execution, a public processor-observation API, merge, compiler baseline promotion, or release.

## 2. Mandatory predecessor gates

All of these gates must be individually PASS on a compatible source/test/workflow head:

| Gate | Required result |
|---|---|
| NC.3B.3A | Unique per-function failure paths; exact function/phase ranges; Windows-legal epilogues; full nonvolatile state inventory |
| NC.3B.3B | Deterministic version-1 UNWIND_INFO encoder; 24+ golden/negative assertions; zero skips |
| NC.3B.3C | PE .pdata/.xdata and Exception Directory index 3; deterministic link map; legacy imports/exports/relocations preserved |
| NC.3B.3D | Independent PE parser; six positive fixtures; 28+ malformed mutations rejected; zero mutations executed |
| NC.3B.3E | Windows RtlLookupFunctionEntry and RtlVirtualUnwind; all required synthetic CONTEXT and stack sentinel assertions pass |
| NC.3B.3F | Full exact-head integration, inherited regression, artifact/hash inspection, and machine-readable acceptance decision |

No later gate may convert a failed or missing earlier gate into PASS. No test may be silently skipped. Any mismatch is FAIL or BLOCKED, with exact diagnostic and retained evidence.

## 3. Exact-head source and evidence consistency

The final candidate must bind:
- compiler source SHA and full Git commit;
- Stage0 test-only intrinsic registration state;
- PE verifier source SHA;
- new unwind encoder source SHA;
- new linker source SHA;
- independent verifier source SHA;
- all NC.3B.3A–3E test source hashes;
- all workflow YAML hashes;
- every generated EXE/DLL fixture SHA;
- every report and manifest SHA;
- Windows runner identity, build, architecture and PowerShell version.

The workflow must fail if:
- the branch/head does not match the candidate manifest;
- any required source or test is absent;
- a tracked source/test/workflow file changes between hash-before and hash-after;
- an artifact member is omitted, duplicated, size-mismatched, or hash-mismatched;
- an OS test is skipped, cancelled, or not executed;
- the PE fixture tested by Windows differs from the PE fixture checked by the independent verifier;
- a later commit is substituted for the tested code head.

If tests require different commits, use an explicit immutable candidate manifest mapping each evidence item to its exact source SHA and explain why the sources are compatible. Prefer one exact source/test/workflow head for all tests.

## 4. Required integrated fixture matrix

Build from Sharnou source with the production Stage0 compiler, never hand-author the final PE image:

1. Executable entry with nonleaf stack frame and entry-specific termination path.
2. One-export DynamicLibrary with true-leaf DllMain and nonleaf exported function.
3. Two or more exported functions with distinct frame sizes and distinct failure paths.
4. Large stack-probed function with a frame greater than 4 KiB.
5. Function with arithmetic overflow/divide-by-zero failure branch.
6. Function with output/runtime failure branch where permitted by the output profile.
7. Nonvolatile register fixture covering each function-wide prologue push (RBX/RSI/RDI as actually required) and reverse-order epilogue POP.
8. True leaf callback control with no function-table record.
9. One-function-one-range v1 control; reject any CHAININFO, split fragment, or body-only nonvolatile state phase.

Every image must have an exact PE SHA-256, source input hash, section map, import/export inventory and Exception Directory report.

## 5. Inherited regression gate

All inherited suites remain byte-identical and retain their frozen cardinality. They must pass on the final candidate head:

- NC.3A contract: 62/62.
- R2.6: 170/170.
- R2.7.1–R2.7.10: 158/158.
- Frozen Stage 7A: 23/23.
- NC.3B.1 stack probe: 4/4.
- NC.3B.2 RBX save/restore/caller sentinel: 12/12.
- DLL export profile: 26/26.
- Native DLL host invocation: 33/33.
- String pointer/length ABI: 11/11.

No frozen test source or baseline manifest may be modified to increase or reduce its expected case count. All new tests live in separate NC.3B.3-specific harnesses and workflows.

If a suite cannot run on the final head, record BLOCKED; do not substitute historical results from a different code head without explicitly labeling them as inherited historical evidence.

## 6. New unwind-specific aggregate gate

The aggregate workflow must call the dedicated submilestone harnesses and preserve their independent reports:

- NC.3B.3A: at least 16 layout/failure ownership assertions plus the additional legal-epilogue and nonvolatile phase tests.
- NC.3B.3B: at least 24 encoder golden/negative assertions.
- NC.3B.3C: at least 20 PE construction/layout assertions.
- NC.3B.3D: at least 6 positive image controls and 28 negative mutations, none executed.
- NC.3B.3E: at least 8 lookup probes, 8 caller-state virtual-unwind assertions, 6 prologue contexts, 4 epilogue contexts, 4 prologue-saved nonvolatile register tests, 2 leaf controls, and repeatability checks.

All count requirements are minimum floors. They are not aggregate-only green booleans: every case ID, expected result, actual result, skip state, diagnostic, and relevant input hash must be retained.

## 7. PE and import-table invariant gate

Independently parse the final EXE and DLL images and prove:
- DataDirectory index 3 has a correctly bounded Exception Directory.
- .pdata contains sorted 12-byte AMD64 RUNTIME_FUNCTION records.
- every UnwindData RVA is DWORD-aligned and resolves to a valid version-1 UNWIND_INFO in .xdata.
- every nonleaf code range is fully described and every omitted leaf is proven to be a true leaf.
- all code ranges are sorted, nonempty, nonoverlapping, and inside executable .text.
- prologue operation offsets, frame size, saved nonvolatile locations, and epilogues agree with emitted bytes.
- the Exception Directory and .pdata/.xdata do not alias the Base Relocation Directory, imports, exports, or other sections.
- original import descriptors, lookup table entries, IAT RVAs, named imports, exports and relocation records remain unchanged for matching source input.
- the DynamicLibrary EXPORTED-1 profile remains zero-import.
- no ntdll.dll import, third-party DLL payload, or copied Windows system binary is introduced.

The ordinary EXE's existing imported DLL family remains unchanged. Kernel32.dll may be called by the Windows test harness for its documented unwind APIs, but static Sharnou unwind metadata adds no OS API import.

## 8. Windows OS acceptance gate

For the exact generated PE hash:
- map the Sharnou DLL with the Windows loader;
- retrieve the loaded image base;
- query static runtime function entries with RtlLookupFunctionEntry;
- compare the returned entries with the independent file parser and the link map;
- call RtlVirtualUnwind for legal function-body, prologue, and epilogue PCs;
- prove caller RIP, caller RSP, RBP, and every prologue-saved nonvolatile sentinel are restored;
- prove genuine leaf functions use the implicit leaf path;
- repeat with independent stack and register sentinels;
- ensure the OS calls use the module's static PE function table, not a dynamic table registered for a test thunk.

If language-level SEH propagation is not separately tested, the final claim must be limited to static function-table lookup and RtlVirtualUnwind qualification. Do not claim C++-style exception handlers, language-specific handlers, destructors, or complete SEH interoperability.

## 9. Windows version and deployment boundary

A GitHub-hosted Windows Server runner qualifies that runner build. It does not, by itself, establish a Windows 10 client runtime qualification.

The report must record exact OS product/build/architecture. If Windows 10 compatibility is a release requirement, obtain a separate Windows 10 x64 run using only already-present Windows facilities and the existing Sharnou Engine-only installation policy. Do not install toolchains, SDKs, or external test utilities on the user's PC.

## 10. Required deterministic evidence package

Create one ZIP with:
- final candidate manifest;
- full commit and blob SHA inventory;
- NC.3B.3A–3E subreports;
- full inherited regression logs;
- PE fixtures and SHA-256;
- independent PE parse reports;
- .pdata/.xdata decoded records;
- Windows OS lookup and virtual-unwind raw observations;
- CONTEXT layout self-test and synthetic stack descriptions;
- module/import inventory distinguishing shipped files from OS-loaded modules;
- all positive and negative test cases;
- per-file byte size and SHA-256 manifest;
- final machine-readable GO/NO-GO decision.

The artifact must be deterministic for the same source and runner inputs apart from explicitly excluded time/run metadata. The test report must state which fields are nondeterministic and exclude only those fields from the reproducibility digest.

## 11. Acceptance decision values

The machine decision must use one of:
- PASS_UNWIND_QUALIFIED: all predecessor, PE, Windows OS and regression gates pass.
- BLOCKED_MISSING_EVIDENCE: required source, workflow, artifact, or OS observation is absent.
- FAIL_METADATA: PE/parser/opcode/range/section invariant failed.
- FAIL_OS_UNWIND: Windows lookup or virtual-unwind differs from the expected caller state.
- FAIL_REGRESSION: any frozen or required regression suite failed.
- FAIL_PROVENANCE: exact-head, hash, import/export, or artifact identity binding failed.

Only PASS_UNWIND_QUALIFIED closes NC.3B.3A–3F. It does not authorize CPUID instruction execution. That remains subject to NC.3B.4, NC.3B.5 and NC.3B.6, including separate explicit authorization.

## 12. Hard boundaries

- No CPUID/XGETBV emission or execution.
- No merge, release, baseline promotion, or default-branch update.
- No modification of frozen historic test sources/manifests.
- No toolchain installation, C++, C++ wrappers, CMake, external compiler/assembler/linker, or package bootstrap.
- No Windows system DLL copied, bundled, disguised, modified, or replaced.
- No fabricated run, generated PE, OS pass, SHA, or artifact.
- Every missing gate remains explicitly BLOCKED.

**Disposition:** integration acceptance contract only. NC.3B.3A–3F are not claimed complete by this specification.


## 13. NC.3B.3F implementation and final exact-head Windows acceptance

### 13.1 Implemented integration workflow

NC.3B.3F now contains:
- `Tests/Test-NC3B3FUnwindIntegrationAcceptance.ps1` — consumes exact-head predecessor reports and individual workflow step outcomes; checks source-head consistency, positive PE fixture hashes, predecessor status, regression cardinalities, Windows OS lookup/unwind counts, cleanup, and schema shape; then produces a machine-readable decision and evidence package.
- `.github/workflows/nc3b3f-unwind-integration-acceptance.yml` — checks out the exact PR head, reruns all NC.3B.3A–3E suites in dependency order, reruns the frozen regression matrix, and invokes the aggregate acceptance step.
- `Schemas/NC3B/Unwind-Integration-Decision-v1.schema.json` — machine decision schema, including explicit diagnostics.

The workflow fails closed. A skipped or missing predecessor/test/report cannot produce PASS. The aggregate records five predecessor gates, nine inherited regression gates, independently parsed PE fixtures, Windows OS lookup/virtual-unwind counts, source/test/workflow hashes, and a deterministic evidence-manifest and package inventory.

The evidence ZIP has stable entry ordering, fixed ZIP timestamps and no compression. The archive contains run-specific Windows observations and their absolute address values; consequently its exact ZIP SHA is a per-run evidence identifier, not a promise that separate Windows processes will produce byte-identical raw OS observations. The decision's `artifact.sha256` is the SHA-256 of the evidence manifest; the exact ZIP SHA is separately written to the `.zip.sha256` sidecar and also recorded by the GitHub artifact service.

### 13.2 Final exact-head Windows result

**Workflow:** [NC.3B.3F run #14 — 47445430180](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47445430180)  
**Exact source head:** `eaa28d7dd758ccf7113233e36c0d77c0b3f00325`  
**PR base:** `nc/nc-3b-3e-windows-os-unwind-qualification` at `76ffbd504979286e2460ac45b76740447d67a874`  
**Workflow conclusion:** SUCCESS. All 22 job/post-job steps completed; zero failed and zero skipped.

**Aggregate decision:** `PASS_UNWIND_QUALIFIED`  
**Predecessor gates:** 5/5 PASS.  
**Frozen regression gates:** 9/9 PASS.  
**Windows OS evidence:** 88 function-table lookup cases, 81 virtual-unwind cases, zero skipped.

Exact-head suite evidence:
| Suite | Result |
|---|---:|
| NC.3B.3A function ownership | 57 passed / 0 failed / 0 skipped |
| NC.3B.3C PE writer/integration | 64 passed / 0 failed |
| NC.3B.3C PE mutation verifier | 42 passed / 0 failed |
| NC.3B.3D independent PE verifier | 45 passed / 0 failed; 10 positive fixtures and 34 mutations |
| NC.3B.3E Windows OS unwind | 179 passed / 0 failed; 88 lookups and 81 virtual unwinds |
| NC.3A contract | 62 / 62 |
| R2.6 | 170 / 170 |
| R2.7.1–R2.7.10 | 158 / 158 |
| Stage 7A | 23 / 23 |
| NC.3B.1 stack probe | 4 / 4 |
| NC.3B.2 RBX ABI and caller sentinel | 12 / 12 |
| PE32+ DLL export profile | 26 / 26 |
| Native DLL host invocation | 33 / 33 |
| Win64 string pointer/length ABI | 11 / 11 |

The aggregate reported **5/5 predecessor gates and 9/9 regression gates PASS**. The OS harness also confirmed all synthetic allocations were released and all generated modules were unloaded. PE hashes from the static Windows-loaded fixtures were cross-checked against the independent positive-fixture ledger.

### 13.3 Evidence artifacts

**Deterministic inner evidence package:** `nc3b3f-unwind-qualified-eaa28d7dd758.zip`  
**Inner ZIP SHA-256:** `e960f8b3059edacf4a43786183e318553d98bb4dd528ebd42243ba83929008ca`

**GitHub workflow artifact:** `nc3b3f-unwind-integration-47445430180-attempt-1`  
Artifact ID: `15899054213` · Size: `369,951` bytes · GitHub artifact digest: `0c05b93d9b608bf3dcf38dc4092c689ca18f390cd2e0c832968f9b8f11cd0153`.

The uploaded artifact includes the aggregate ZIP, separate machine decision and ZIP hash, all five predecessor evidence reports, generated PE fixtures and the supporting regression evidence directories. The aggregate decision JSON is `Build/NC3B/IntegrationAcceptance/nc3b3f-unwind-acceptance-decision.json`.

### 13.4 Final engineering disposition

**NC.3B.3A through NC.3B.3F: PASS_UNWIND_QUALIFIED for the admitted AMD64 PE32+ Version-1, Flags-0, full-function nonvolatile-push profile.**

This acceptance establishes:
- Sharnou-generated function ranges and legal prologue/epilogue ownership.
- Deterministic UNWIND_INFO encoding.
- Actual PE .pdata/.xdata and Exception Directory index 3 integration.
- Independent serialized-PE validation and malformed-metadata rejection.
- Windows static function-table lookup and OS virtual-unwind behavior for the tested code states.

It does **not** establish language-specific SEH dispatch, exception handlers or termination handlers, catch/destructor semantics, CHAININFO, split ranges, or asynchronous exception propagation. Those are outside the admitted v1 profile.

No CPUID or XGETBV instruction was emitted or executed. No production processor-observation API is authorized. No compiler import-table expansion, system-DLL replacement, merge, release, or default-branch update is authorized.

PR #164 remains OPEN / DRAFT / UNMERGED pending formal review. NC.3B.4, NC.3B.5 and NC.3B.6 remain separate mandatory gates before any future processor instruction implementation or execution.
