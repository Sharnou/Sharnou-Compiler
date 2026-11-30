# Sharnou Compiler Integrity Audit — 2026-11-30

**Campaign:** CA-2026-11-30  
**Audit branch:** `devagent-compiler-audit-20261130`  
**CA-1.1 verifier branch:** `devagent-peverifier-iat-fix-20261130` (PR #79)  
**CA-1.2 Stage0 branch:** `devagent-stage0-iat-array-layout-fix-20261130` (PR #80)  
**CA-1 tested source head:** `b1fb9a703e44a691d76726d5472444bd68dfcd2e`  
**Parent candidate:** `devagent-h4-e3-2-import-layout-fix1-20261130`  
**Parent source head:** `db54343c486903c051d9e6aaf60555176489f2fb`  
**Tracking issue:** [#77 — Compiler integrity audit: IAT verifier integrity](https://github.com/Sharnou/Sharnou-Compiler/issues/77)

## 1. Objective and safety boundary

Perform a systematic audit of the Sharnou Stage 0 compiler, its PE32+ linker, the independent PE verifier, ABI lowering, stack/unwind generation, module loader, built-ins, and output publication. The purpose is to discover defects through source review and adversarial tests, then repair each confirmed defect in a separately hashed candidate with narrowly scoped Windows qualification.

This is an audit campaign, not a blanket claim that all compiler defects can be found or repaired in one pass. A source-level suspicion is not a defect until a bounded reproduction demonstrates it. A static check is not a Windows runtime pass.

No audit task is permitted to:
- rewrite, replace, or silently regenerate the frozen M1-M6 83-case source/tests or the approved E.3.2 evidence;
- modify the original M1-M6 ZIP, embedded sidecar, original compiler/verifier sources, or historical failed replay artifacts;
- alter the repository default branch, merge PR #76, authorize a baseline replacement, or publish a release;
- introduce MSVC, Clang, Visual Studio, MSBuild, an external assembler/linker, or a hidden dependency;
- claim that user-local Windows, runtime, or game behavior passed without actual evidence.

Every repair must begin from the reviewed parent, have a separate candidate hash, include positive and negative tests, and preserve the frozen 83-case reference.

## 2. Frozen reference and provenance

The latest isolated E.3.2 Fix1 candidate was Windows-qualified on exact tested source commit:

`244b7ae83b059b5f40399989b965c69a68cb42af`

Exact-head workflow: [46333190686](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46333190686). Its original five suite totals were:

| Suite | Frozen cases | Qualification result |
|---|---:|---:|
| Stage 2 | 25 | 25/25 |
| Stage 4 | 20 | 20/20 |
| PE verifier | 4 | 4/4 |
| Stage 5 | 25 | 25/25 |
| Stage 6 | 9 | 9/9 |
| **Total** | **83** | **83/83** |

Frozen Fix1 evidence artifact: [15338912261](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46333190686/artifacts/15338912261), 120,749 bytes, SHA-256:

`30a9e022673665691c18e5bad095400c0574646f5166f6b26681bd8e9a886806`

Generated `Hello.exe`: 4,608 bytes, SHA-256:

`8371aad207135aa2213e963b9223dec006ca2db8578bdb215e68bd59dbe4d23e`

Original M1-M6 archive identity:

`0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164`

Original sidecar identity:

`61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9`

Archived verifier identity:

`613593ce105c3cb7ab892d6d9182f83e7070e85cdcd04478a10b525a7680eb80`

Fix1 transformed compiler identity:

`3fc07abc876686820569a30b078a57dc34638a505a9df8f2232114ad07cd9d13`

The original, unmodified M1-M6 compiler's historical result remains 79 executed, 36 passed, 43 failed, 0 skipped. That failed replay is intentionally preserved; it is not the Fix1 candidate result.

**Reference rule:** all future audit workflows must rerun the frozen suite without changing its five drivers, expected outputs, fixtures, compiler archive, or sidecar. Audit-specific tests are additional suites; they never alter the 83-case count.

## 3. Audit workstreams

### CA-1 — PE verifier and linker integrity (active)

Primary files:
- `Tools/SharnouPEVerify.ps1`
- `Stage0/SharnouCompiler.ps1`
- `Tests/PEVerifier/Test-PEVerifierIatIntegrity.ps1`

Audit invariants:
1. Import descriptors form a bounded array ending in exactly one fully zeroed 20-byte terminator.
2. Each descriptor's lookup table and IAT table are separately section-backed, aligned, terminated, and bounded.
3. DataDirectory[12] covers every FirstThunk array, including each null qword.
4. Import descriptor storage, lookup storage, IAT storage, DLL strings, and import-by-name records obey the compiler's reviewed disjoint layout.
5. Every on-disk IAT entry equals its corresponding lookup entry before loader binding; every IAT has a zero terminator.
6. FirstThunk arrays cannot overlap each other or the descriptor array.
7. Relocation directory blocks, entries, and targets are bounded and match actual relocation-bearing fields.
8. Section raw/virtual ranges, alignment, characteristics, image/header sizes and data directories remain internally consistent.

Initial source review identified that the verifier only checked the IAT data-directory range was within `.idata` and at least eight bytes long, while checking that individual FirstThunk slots were section-backed.

**CONFIRMED BY WINDOWS POWER SHELL 5.1 MUTATION REPRODUCTION:** exact-head run [46385155224](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46385155224), tested commit `faf2d1e3dec6943bdcd20051908afc8e251e6ee3`, compiled and verified a clean baseline PE, then independently mutated copies. The unchanged verifier accepted all five malformed images: under-reported IAT directory, import/IAT directory overlap, FirstThunk/lookup value mismatch, nonzero IAT terminator, and overlapping FirstThunk arrays. The run reported 5/5 reproduced and 9 audit assertions passed.

Pre-fix evidence artifact [15360303530](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46385155224/artifacts/15360303530), 9,643 bytes, SHA-256 `a22d2d3abe3b0086ba7d304f53e9986267136a2e4ccd2ed67faaa1d763a705d0`, includes the clean baseline, five mutated executables, and `pe-verifier-pre-fix-observations.v1.json`. The JSON records clean baseline accepted and all five malformed cases accepted by the pre-fix verifier.

CA-1.1 verifier hardening was implemented separately in PR #79: directory disjointness, complete FirstThunk coverage including zero terminators, alignment/raw backing, pairwise FirstThunk range validation, IAT/lookup byte identity and IAT terminator checks.

The first candidate run exposed a second confirmed generator defect in Stage0: descriptor 7's USER32 IsWindow array at `.idata+0x168` includes a zero qword at `0x170`, while descriptor 8's KERNEL32 process-query table was incorrectly placed at `.idata+0x170`. CA-1.2 fixed this separately in PR #80 by moving the four-process-API group to `.idata+0x178` and updating every native-smoke, typed API, import-set and stdlib IAT mapping.

The combined exact-head candidate `b1fb9a703e44a691d76726d5472444bd68dfcd2e` passed Windows push run [46387172493](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46387172493) and PR run [46387209850](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46387209850). CA-1 mutation tests passed **119 assertions**; clean PE accepted; all five malformed mutations rejected with their specific diagnostics; report JSON recorded zero malformed images accepted. Artifact [15361222219](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46387172493/artifacts/15361222219) was downloaded and independently inspected: 11 disjoint section-backed FirstThunk arrays, 33 imports, matching IAT/lookup qwords and zero terminators.

The same candidate workflow passed H.4.0-B and the unchanged E.3.2 candidate replay at 83/83; the separate unmodified historical M1-M6 failure remains preserved. CA-1 is now Windows-qualified on the isolated PR #79/#80 stack, but neither PR is merged or baseline-authorized.

Mutation cases:
- under-reported IAT directory;
- IAT directory aliasing the import descriptor directory;
- IAT/lookup value mismatch;
- nonzero IAT terminator;
- two descriptors sharing/overlapping a FirstThunk table.

The clean compiler-produced PE must pass every test before mutations are applied. Each mutation starts from the same immutable byte copy.

### CA-2 — Frontend, parser, type system, and semantic analysis

Files: `Stage0/SharnouCompiler.ps1`, source fixtures, and Stage 7A/ABI tests.

Audit targets:
- lexer progress and token-boundary invariants; ASCII and line/column correctness;
- literal range handling, unary minimum integer, arithmetic overflow/divide edge cases;
- parser recursion/depth behavior and bounded diagnostics for malformed nesting;
- module import cycles, path canonicalization, duplicate symbols, namespace collisions;
- function signatures, return typing, unreachable/unsupported constructs, lexical scope and shadowing;
- static constant evaluation consistency with generated runtime semantics.

Required adversarial inputs include deeply nested blocks/expressions, truncated strings/comments, invalid escapes, integer boundary matrices, duplicate module/function/parameter declarations, cyclic/duplicate imports, and deterministic parser termination. Any recursion limit added must fail with a source-located diagnostic rather than stack exhaustion.

### CA-3 — AMD64 code generation and Windows x64 ABI

Files: `Tools/SharnouWin64Abi.psm1`, `Tools/SharnouWin64OsUnwind.psm1`, ABI lowering in Stage0 and `Tests/RuntimeABI`.

Audit targets:
- register and stack argument placement, shadow space, call-site alignment and outgoing-frame size;
- signed/unsigned narrow-value extension and return-value normalization;
- volatile/nonvolatile register preservation and nested call temporaries;
- stack-slot bounds, frame-layout arithmetic and stack-probe behavior;
- callback restrictions and exact signature/descriptor identity;
- imported-call targets sourced from canonical signature/IAT maps;
- live Windows API probes to complement instruction-byte checks.

Tests must include argument counts 0 through 16, all supported scalar widths, boundary bit patterns, pointer/null cases, stack arguments, nested native calls, and fail-closed rejection of unsupported callbacks/aggregates/variadics.

### CA-4 — PE emission, relocations, unwind metadata and loader-facing consistency

Audit image-construction routines in `Stage0/SharnouCompiler.ps1` and the independent verifier. Check all write offsets, section-size growth, cross-section references, relocation arithmetic, exception-table ordering, unwind-code slot counts/order, frame-base states and entry-point coverage.

Mutation tests should corrupt each header/data-directory field independently, truncate data at every boundary of interest, overflow section/RVA arithmetic, duplicate or overlap sections, misalign relocation targets, and corrupt unwind opcodes/slots/padding. Each malformed image must fail with a stable diagnostic without an unhandled index/cast exception.

### CA-5 — Module loading, runtime built-ins, output transaction and failure cleanup

Audit source/module file handling and compiler publication behavior:
- path traversal and canonical path identity for imports;
- bounded source and module sizes, deterministic cycle detection, duplicate-file aliasing;
- file/asset API length and bounds behavior;
- string lengths, embedded NUL behavior, buffer pointers and conversion boundaries;
- temporary output ownership, pre-existing destination handling, build failure cleanup, atomic replacement and last-known-good output preservation;
- deterministic diagnostics and no partially written executable after failure.

**CA-5.1 static review finding — pending Windows reproduction:** `Stage0/SharnouCompiler.ps1` resolves the output path and immediately deletes any existing destination at line 3742, before module loading, parsing, semantic analysis, code generation, or PE verification. Later it writes directly to the final path and deletes that path if post-write verification fails (lines 4146–4150). The only early identity guard compares the output path to the root source file; it does not compare against transitive imported module paths. This creates two specific hypotheses: (1) a syntax/semantic error destroys a previous last-known-good executable; (2) selecting an imported module as the output path destroys that source before the module loader reads it. Tracking issue #82 and `Tests/Compiler/Test-OutputTransaction.ps1` now exercise both scenarios. Pre-fix Windows run [46389376863](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46389376863) is in progress; neither hypothesis is marked confirmed until its observation artifact is inspected.

### CA-6 — Cross-component and regression consistency

Run the audit suites against the same exact compiler revision and retain manifests/hashes for source, generated PE, verifier, tests and artifacts. Any proposed semantic change must pass both its focused adversarial tests and the frozen 83-case reference.

## 4. Repair/qualification protocol

For each confirmed defect:
1. Record the exact source commit and immutable reproducer.
2. Add a regression test that fails against the pre-fix code (or a captured pre-fix observation manifest).
3. Patch only the owning subsystem.
4. Add both positive and negative tests, including malformed boundary cases.
5. Run the Windows PowerShell 5.1 and native PE matrix on exact head.
6. Rerun frozen M1-M6 83/83 unchanged.
7. Inspect generated executable bytes and artifact inventories independently.
8. Record before/after source and executable SHA-256, exact workflow/run IDs and result totals.
9. Keep the candidate draft until review. Never automatically promote it to baseline/default/release.

## 5. Current campaign state

- E.3.1 rejected-PE capture and independent root-cause identification: COMPLETE.
- E.3.2 isolated import-layout Fix1 Windows qualification: PASS 83/83.
- Frozen historical original M1-M6 failure: PRESERVED.
- CA-1 pre-fix evidence: 5/5 malformed PE verifier gaps confirmed in Windows run #46385155224; artifact #15360303530 retained.
- CA-1.1 verifier hardening (PR #79) + CA-1.2 Stage0 FirstThunk layout fix (PR #80): exact-head Windows push run #46387172493 and PR run #46387209850 both PASS on `b1fb9a703e44a691d76726d5472444bd68dfcd2e`; mutation suite 119 assertions passed; clean PE accepted; all five malformed mutations rejected for their intended diagnostics; artifact #15361222219 independently inspected.
- The same combined candidate passed H.4.0-B and the unchanged E.3.2 frozen candidate replay at 83/83. The original unmodified M1-M6 historical failure remains separately preserved (79 executed, 36 passed, 43 failed, 0 skipped).
- CA-1: WINDOWS-QUALIFIED ON ISOLATED STACK; PR #79/#80 remain OPEN / DRAFT / UNMERGED; default branch and frozen baseline unchanged; no promotion authorized.
- CA-5.1 output transaction pre-fix audit: source-level destructive behavior identified; Windows mutation harness added for two cases; run #46389376863 IN_PROGRESS; issue #82 tracks the finding; no repair started.
- CA-2 through CA-6 (remaining sub-workstreams): PLANNED, NOT YET EXECUTED.
- Default branch, frozen baseline, PR #76 and release: unchanged / no promotion authorized.

**Do not report the broad audit complete until every workstream has explicit test evidence. CA-1 is qualified in its isolated candidate stack; CA-2 through CA-6 remain open. No baseline or release promotion is authorized.**
