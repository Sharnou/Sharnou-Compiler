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

A separate test will determine whether the compiler removes an existing output before compilation is known to succeed; this is currently a review question, not a confirmed finding.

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

## 5. Current campaign state — 2026-11-30

### Frozen reference and historical record

- E.3.2 Fix1 remains the frozen 83-case candidate reference. The current CA-4.4 full Windows workflow [46429244052](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46429244052) reran it successfully: artifact [15382838709](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46429244052/artifacts/15382838709), 120,737 bytes, SHA-256 `4dc1e88a9f7939e70c6f6412d650cee30e9c96a378104b74fc9116f8d52b3f69`; exactly 83 executed, 83 passed, zero failed, zero skipped. All 44 generated-PE inventory entries and 64 evidence inventory entries matched actual ZIP member bytes and SHA-256.
- The original unmodified M1-M6 compiler replay remains FAILED_PRESERVED: 79 executed, 36 passed, 43 failed, zero skipped. Current workflow artifact [15383013425](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46429244052/artifacts/15383013425). This historical failure is never replaced by candidate results.
- Original archive, sidecar, archived verifier and five original suite-driver sources remain hash-pinned; no baseline promotion, default-branch update or release is authorized.

### Audit workstream dispositions

- **CA-1 — PE IAT/import integrity:** five pre-fix malformed-image gaps confirmed; CA-1.1 verifier and CA-1.2 Stage0 FirstThunk layout fixes passed 119 post-fix assertions in exact-head runs #46387172493 / #46387209850. PRs #79/#80 remain OPEN / DRAFT / UNMERGED.
- **CA-2 — frontend/resource recursion:** CA-2.1 reproduced four PowerShell CallDepthOverflow cases at depth 768; 768-module acyclic control succeeded. CA-2.2 bounded parser/AST depth repair passed 13/13 adversarial cases in run #46405082448. PRs #85/#89 remain draft.
- **CA-3 — U64 immediate/codegen boundary:** CA-3.1 reproduced high-bit U64 immediate lowering failures; CA-3.2 candidate added unsigned-preserving immediate encoding and passed the relevant Windows high-bit patterns, 81 ABI planner cases and frozen 83-case replay. PRs #86/#87 remain draft pending review.
- **CA-4.1 — entrypoint/unwind consistency:** two self-consistent malformed AddressOfEntryPoint mutations were accepted pre-fix (entry 0x1001 skipped PUSH RBP; entry 0x13C2 targeted an unwind-unlisted leaf helper). Audit PR #91; pre-fix run #46415337556.
- **CA-4.2 — entrypoint/unwind repair:** verifier now binds the Stage0 entry RVA to the first bounded RUNTIME_FUNCTION.BeginAddress. Both previous mutations reject with the intended diagnostic; run #46426176499 succeeded and reran frozen E.3.2 83/83. PR #92 remains draft.
- **CA-4.3 — SizeOfHeaders/section permissions audit:** run #46428342466 confirmed three pre-fix gaps: SizeOfHeaders 0x200 under-reported section table end 0x278; executable .idata accepted; writable .reloc accepted. Artifact #15383715990 retains baseline and all three one-field mutants. PR #93 is audit-only and draft.
- **CA-4.4 — header/permission repair:** SizeOfHeaders now equals the FileAlignment-rounded complete header/section-table extent; .idata must be read/write and non-executable; .reloc must be read-only initialized discardable data. Full Windows workflow [46429244052](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46429244052) succeeded on code head `a669cfb823b96b5e85e1c13f4cdb98d1d5cc1151`. Artifact [15384751649](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46429244052/artifacts/15384751649) records clean baseline accepted, 3/3 malformed images rejected, zero accepted, seven assertions. PR #94 remains draft.
- **CA-5 — output transaction:** CA-5.1 reproduced destructive output overwrite/alias cases; CA-5.2 atomic last-known-good output publication repair passed Windows run #46403116332. PRs #84/#88 remain draft.
- **CA-6 — cross-component/provenance consistency:** NOT YET EXECUTED; remains open.

### Next audit targets

CA-4 is not complete. The next bounded pre-fix audit should cover base-relocation block PageRVA alignment and block/range arithmetic, then data-directory containment/overlap and SizeOfImage/section arithmetic. Later CA-4 probes must exercise full .pdata/.xdata extent, unwind opcode slot ordering/padding, chained unwind and handler relationships. Each pre-fix finding requires actual Windows mutation evidence before a separately hashed repair PR is created.

### Promotion controls

- Audit and repair PRs #78–#94 in the active stacks remain OPEN / DRAFT / UNMERGED unless individually stated otherwise; do not merge automatically.
- CA-1 through CA-5 have bounded findings/repairs under isolated candidates. CA-6 remains open, so the **overall compiler audit is NOT COMPLETE**.
- Frozen E.3.2 stays 83/83. Historical original M1-M6 replay stays 79/36/43/0. No test source, archive, sidecar, default branch, baseline approval or release may be modified/promoted without explicit owner authorization.
