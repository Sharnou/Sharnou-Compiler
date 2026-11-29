# Current handoff status - 2026-11-29

> This addendum supersedes the initial audit snapshot below for current milestone status. The original sections are retained as the historical H.4.0-A source-graph and provenance record.

## Current milestone ledger

| Milestone | Exact evidence | Current disposition |
|---|---|---|
| H.4.0-A | Audit branch commit `feec3c852de9127257008ffdda7ef9d5e0d0bfc1`; inherited run #46205077020 and #46205083807 passed 266/266 inherited cases | STATIC AUDIT COMPLETE |
| H.4.0-B | PR #60 exact head `50f2503a6fb0c368b60b6c76ae99808cf16f129f`; Windows run #46233908168 SUCCESS; stack-probe/unwind 6/6; native runtime ABI PASS | PATH-LIMITED TRANSPLANT QUALIFIED; PR OPEN/DRAFT/UNMERGED |
| H.4.0-C | PR #62 exact head `185caf4c0d73e7caae93bdea1e688aa40baebb67`; Windows run #46239233934 SUCCESS; typed planner 59/59; generated-call matrix PASS; native IAT runtime/compile matrix PASS | DECLARED SUBSET WINDOWS-QUALIFIED; PR OPEN/DRAFT/UNMERGED |
| H.4.0-D | Draft PR #63; tracking issue #64; branch `devagent-gfx-h4-0d-windows-os-unwind-20261129`; exact head `184408e4c3edd7d7338c71fb843abfe720d6af0e`; Windows run [#46242301063](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46242301063) SUCCESS; D.1 36/36 | D.0 DESIGN COMPLETE; D.1 WINDOWS_TEST_PASSED; D.2-D.5 PENDING; OS UNWIND NOT QUALIFIED; ABI NOT ACCEPTED |
| H.4.0-E | M1-M6 original-member provenance and R25-R4 comparison have not been independently resolved | BLOCKED |
| H.4.0-F | Final foundation reconciliation and acceptance | NOT STARTED |

## H.4.0-C completed scope and limits

H.4.0-C replaces the stack-only IAT path with a typed signature and one centralized register-plus-stack placement emitter for the declared imported native-call surface. The shared ABI module classifies signed/unsigned 8/16/32/64-bit integer types, pointer/handle values and void returns; it rejects unsupported floating/vector, aggregate and arbitrary callback shapes. The current Sharnou source-language generated-function subset remains signed i32.

The exact-head tests cover:
- Windows x64 stack-probe/unwind: 6 passed, 0 failed.
- Typed ABI planner: 59 passed, 0 failed.
- Generated direct calls: 0, 1, 2, 3, 4, 5, 6, 8, 12 and 16 arguments.
- Native IAT runtime: pointer-sized HANDLE argument/return, DWORD/BOOL and signed INT32 return handling.
- Manifest-backed `Ws2_32!WSAGetLastError` only as a bounded safe smoke import; no WSAStartup, DNS, sockets or network exchange.
- D3D11 12-argument compile-only PE emission and independent verification; no GPU runtime qualification.

Two `wsprintfA` uses are pinned specialized variadic expansions; general variadic ABI calls remain unsupported.

## H.4.0-D handoff

H.4.0-D will exercise the Windows OS unwinder against generated PE frames using `RtlCaptureContext`, `RtlLookupFunctionEntry` and the x64 seven-parameter `RtlVirtualUnwind` prototype. Its design must capture trusted caller RIP/RSP/RBP oracles, validate nonvolatile registers, test nested generated frames, true-leaf behavior and a greater-than-one-page stack-probed frame. D.0 is design-only until its implementation and exact-head Windows OS runtime suite pass.

H.4.0-E baseline provenance and H.4.0-F final acceptance remain mandatory. A green H.4.0-B/C workflow does not constitute final ABI acceptance.

# DGA-GFX-0.5H.4.0 - ABI Foundation Reconciliation and Qualification

**Tracking issue:** [#58](https://github.com/Sharnou/Sharnou-Compiler/issues/58)  
**Parent milestone:** DGA-GFX-0.5H.4, [issue #56](https://github.com/Sharnou/Sharnou-Compiler/issues/56), [design PR #57](https://github.com/Sharnou/Sharnou-Compiler/pull/57)  
**H.4 design parent:** `devagent-gfx-h4-native-typed-imports-20261129` at `ec37ef598fe1db88a80c53436f7ee11ede39442e`  
**H.4.0 audit branch:** `devagent-gfx-h4-0-abi-reconcile-20261129`  
**Audit date:** 2026-11-29  
**State:** STATIC RECONCILIATION COMPLETE / ABI SOURCE INTEGRATION NOT STARTED / QUALIFICATION BLOCKED

## 1. Engineering decision

PR #17 is the preferred ABI source candidate for a path-limited transplant because it is a strict descendant of PR #16 and carries the stack-probe/unwind tranche plus later runtime ABI probes. Do not merge PR #16 or PR #17 into H.4 and do not merge the complete PR #17 branch. The histories diverge from H.4 by 208 commits at their common base, so a wholesale merge would import unrelated project history and stale state.

H.4.0 will transplant only reviewed ABI source and test changes from the pinned PR #17 snapshot. That transplant has **not** yet been performed. PR #18 is excluded: it bundles the separate DevAgent process-broker implementation, and its historic ABI workflow results do not qualify the current PR #18 head.

Two ABI closure gaps remain visible in PR #17 source: (1) imported-call arguments RCX/RDX/R8/R9 are still manually prepared instead of being derived from the complete signature, and (2) there is no Windows OS `RtlVirtualUnwind` runtime-walk test. The M1-M6 baseline provenance chain also needs correction before its 83-case result can be treated as a fully verified replay of the original source archive.

## 2. Immutable source graph

| Node | Exact identity | State |
|---|---|---|
| H.3 qualified parent | `34c710f6ae49dab1d6f9e665808c5d0d3f091dca` | PR #55 open/draft/unmerged |
| Common base | `f80dae6fc6efccce84bc733a7529664085b3250e` | Common ancestor |
| PR #16 stack/unwind candidate | `2b5e293a053b82925ddac4d07668114323f7fa08` | Open/unmerged |
| PR #17 runtime ABI candidate | `3272a095dd697541f7f3fd4d0a6636178028b8ca` | Open/draft/unmerged |
| PR #18 current broker candidate | `ffd6dc9bd7ea086d01d79d89b7675629e41f6ada` | Open/draft/unmerged; excluded |

GitHub compare results:
- H.3 versus PR #16: merge base `f80dae6fc6efccce84bc733a7529664085b3250e`; H.3 is 208 commits after the base, PR #16 is 35.
- H.3 versus PR #17: same merge base; H.3 is 208 commits after the base, PR #17 is 66.
- PR #16 versus PR #17: PR #17 is 31 commits ahead and zero behind; its merge base is exactly PR #16 head. PR #17 already contains the PR #16 stack-probe/unwind lineage. Integrating PR #16 separately is unnecessary.
- The historical PR #18 ABI results are tied to earlier commit `3cefcd4dc9ecdd68dee137749a1dbd27f145e88c`, not current PR #18 head `ffd6dc9...`.

The H.3 core source blobs are identical to the common-base blobs:
- H.3 `Stage0/SharnouCompiler.ps1`: `ee01ef77b068df5d149934fbf463c43b34c54bf3`.
- Common-base Stage0: same blob `ee01ef77b068df5d149934fbf463c43b34c54bf3`.
- H.3 `Tools/SharnouPEVerify.ps1`: `3606b57920043882a2277ad41fd0e0578156944a`.
- Common-base PE verifier: same blob `3606b57920043882a2277ad41fd0e0578156944a`.

The candidate PR #17 blobs selected for review are:
- `Stage0/SharnouCompiler.ps1`: `e78ddf79a7ae121e71bf02f3d134f6a2892a24a2`.
- `Tools/SharnouPEVerify.ps1`: `6e49c6b34085338f45b00658f3d6365b3b3bd3bd`.
- `Tests/Test-StackProbeUnwind.ps1`: `b6bc7ce778a3fe2c57786e65479837e317563807`.
- `Tests/Test-RuntimeABI.ps1`: `83a090e86774dc4136a40569ef7917daeafbea76`.
- `Tests/RuntimeABI/RuntimeABICalls.sharnou`: `5217fce5c440174c72a028f09330c290f9bc136f`.

PR #16 exact-head Windows run `45705885349` completed SUCCESS. PR #17 exact-head Windows runs `45719391264` and `45719391201` completed SUCCESS. These are candidate-branch results only, not H.4 results.

H.3 does not contain the PR #17 ABI regression files or baseline/library additions. The H.3 root `Test.ps1` only invokes Stage 7A. H.4.0 must add required test inputs and runner invocations deliberately while preserving the H.4 inherited regression workflow; copying the older PR #17 workflow/docs tree wholesale is prohibited.

## 3. What the ABI candidates actually implement

PR #16 adds the page-by-page stack probe, PE `.pdata/.xdata`, exception directory, version-1 x64 UNWIND_INFO, verifier checks and a native multi-page frame regression. Its recorded code-bearing run `45705513598` reported Stage 7A 24/24, collection imports 2/2 and stack-probe/unwind 6/6.

PR #17 carries PR #16 and adds up to 16 integer arguments for generated Sharnou functions, runtime argument/order probes, nonvolatile register sentinels, live RSP alignment checks, a stack-argument IAT helper and a frozen M1-M6 bundle/runner. Its exact-head runs `45719391264` and `45719391201` are successful for its own candidate head.

### Confirmed remaining gap: the first four imported-call arguments are manual

PR #17's `Emit-Win64CallIat` accepts a target IAT RVA and a list of stack argument descriptors. It reserves shadow/stack space, emits stack values, makes the IAT call and restores RSP. It does **not** take the full ordered signature and generate RCX/RDX/R8/R9.

For example, `Emit-CreateFileForPath` explicitly loads the path into RCX, access flags into EDX, share flags into R8D and NULL into R9D, then calls `Emit-Win64CallIat` only for remaining stack arguments. This is checked stack-argument emission, not full signature-driven call lowering.

H.4.0 must replace this split path with a single signature descriptor that:
1. Preserves argument evaluation order and stores values safely before register assignment.
2. Assigns positions 0-3 to RCX/RDX/R8/R9 using declared width and signedness.
3. Places positions 4+ in outgoing stack slots beginning at RSP+0x20.
4. Allocates the 32-byte shadow store plus stack args and keeps RSP 16-byte aligned at the call instruction.
5. Validates arity, type, width, signedness, pointer direction/ownership, return width and ABI class before emitting bytes.
6. Rejects unsupported float/vector, aggregate-by-value, variadic and callback signatures.

The Windows x64 convention uses the first four positional integer/pointer arguments in RCX/RDX/R8/R9, later arguments on the caller stack, caller-allocated shadow space and call-site alignment. Acceptance must use runtime argument-value tests and emitted-code checks, not comments or a helper name.

## 4. Confirmed OS unwind qualification gap

The PR #16/#17 tests parse `.pdata/.xdata`, validate encodings and execute generated frames. That does not demonstrate that Windows' own unwinder can consume the metadata.

H.4.0 must exercise `RtlLookupFunctionEntry` and `RtlVirtualUnwind` over an actual Sharnou-generated non-leaf frame. The test must capture a controlled context at known instruction positions, invoke the OS unwind routines, and compare recovered caller RIP/RSP and relevant nonvolatile state to the expected caller context. Cover prologue operation boundaries, steady-state body and legal epilogue positions, plus malformed/missing metadata fail-closed cases.

Keep any diagnostic-only test imports separate from the H.1 production network import allow-list; do not introduce an unrestricted loader mechanism in the compiler or emitted runtime. A second custom parser checking Sharnou's own unwind bytes is not an OS unwind-walk test.

## 5. Frozen baseline provenance gap

PR #17's `Tests/BaselineM6/manifest.json` pins:
- M1-M6 archive SHA-256: `0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164`.
- Compressed payload SHA-256: `3dd1d7417874159c0bc625edbbc1e8cee1ae7d8a6ea42f30b4dd80ba92102748`.
- Original `SHA256SUMS.txt` digest: `61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9`.
- The explicit state `members_verified_against_original_sha256_manifest: false`.

The runner validates the compressed bundle and member hashes embedded inside that bundle; it does not independently read the original `SHA256SUMS.txt` or verify original archive bytes. Therefore, the 83-case Windows run is useful execution evidence for that candidate, but does not by itself establish original archive provenance.

A distinct R25-R4 archive is pinned at SHA-256 `CA01AEACB2E35C6E8039E58F15202A01399DAEA3E0A24E7B4D357772C8EF1274`. Issue #9 requires path/content/hash comparison with M1-M6 and says not to assume the two 83-case inventories are equivalent. That comparison remains NOT RUN. Keep both identities separate.

## 6. PR #18 disposition

PR #18 is a later integrated candidate that includes a DevAgent process-broker implementation. Its current head is `ffd6dc9bd7ea086d01d79d89b7675629e41f6ada`. Workflow runs `45772673929` and `45772673986` identify tested head `3cefcd4dc9ecdd68dee137749a1dbd27f145e88c`, not the current PR head. They must not be represented as current-head tests.

PR #18's process-broker code, launch paths and authority changes are outside H.4.0 and must not be transplanted. No model-generated process execution is enabled.

## 7. H.4.0 implementation order

| Step | Deliverable | Status |
|---|---|---|
| H.4.0-A | Commit graph, merge-base, source-blob, workflow and test-inventory ledger | COMPLETE (static audit) |
| H.4.0-B | Path-limited transplant of reviewed PR #17 ABI code/tests onto isolated H.4 branch | NOT STARTED |
| H.4.0-C | Single signature-driven register-and-stack call-lowering path | NOT STARTED |
| H.4.0-D | Native Windows OS unwind test through RtlLookupFunctionEntry/RtlVirtualUnwind | NOT STARTED |
| H.4.0-E | Original M1-M6 provenance and M1-M6/R25-R4 archive comparison | BLOCKED |
| H.4.0-F | Exact-head Windows ABI, baseline and inherited regression qualification | NOT STARTED |

The implementation branch must retain H.3 as its parent and preserve the H.4 workflow. Import only ABI compiler/verifier/test deltas and indispensable fixtures. Do not copy old PR #17 README/governance docs, stale workflow filters, broker design files or unrelated DevAgent code.

## 8. Hard boundary and current disposition

No DNS, socket creation/connection, network traffic, TLS, HTTP, public crawling, tokenizer/inference changes, process broker, model-facing process execution, new process authority, Windows service, or Phase 2B.8/R5 change is part of H.4.0. No default-branch merge, release or production executable publication is authorized.

**H.4.0-A STATIC AUDIT: COMPLETE. H.4.0-B/C/D/F: NOT STARTED. H.4.0-E: BLOCKED ON BASELINE PROVENANCE. H.4.0: NOT IMPLEMENTED / NOT ABI-ACCEPTED.**


### H.4.0-D.1 implementation handoff

D.1 adds diagnostic-only KERNEL32 imports for `RtlCaptureContext`, `RtlLookupFunctionEntry`, and the selected Windows SDK AMD64 eight-parameter `RtlVirtualUnwind` declaration, including the bounded `PVOID* HandlerData` slot. It preserves the H.4.0-C typed call planner and single imported-call emitter. A compiler-owned diagnostic intrinsic exercises real `RtlCaptureContext` with a 16-byte-aligned `0x4D0` AMD64 CONTEXT allocation and guard regions. The independent PE verifier requires all three imports.

D.1 does not perform OS function lookup or virtual unwind. D.2-D.5 remain pending. H.4.0-E original archive/member provenance and H.4.0-F final ABI reconciliation remain mandatory; no H.4.0-D result alone constitutes ABI acceptance.


### H.4.0-D.1 exact-head qualification evidence

Windows run [#46242301063](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46242301063) completed successfully on exact head `184408e4c3edd7d7338c71fb843abfe720d6af0e`. D.1 passed 36/36; H.4.0-B stack-probe/unwind passed 6/6; H.4.0-C typed planner passed 59/59; runtime ABI, generated-call and manifest-backed IAT matrices passed. The independent verifier accepted an AMD64 PE32+ image with six sections, five DLLs and 33 imported APIs. The real `RtlCaptureContext` diagnostic completed with intact guards.

This is D.1 qualification only. D.2-D.5 still need real OS lookup/unwind, nested caller recovery, leaf and large-frame paths, adversarial rejection, and final exact-head qualification. H.4.0-E provenance remains blocked/mandatory and H.4.0-F reconciliation/acceptance remains mandatory. No ABI acceptance is claimed.


## 9. D.2 Windows SDK signature correction - 2026-11-29

The D.2 runtime failure was isolated to the `RtlVirtualUnwind` argument layout, not to function lookup or the bounded runtime-function metadata validator.

On exact tested source head `8d5a4ee0c73c841be09d8d9ed3b2374ab8fd2da9`, Windows Actions run [46252402647](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46252402647) read the selected Windows SDK header on the Windows Server 2025 x64 runner:

`C:\\Program Files (x86)\\Windows Kits\\10\\Include\\10.0.26100.0\\um\\winnt.h`

The installed SDK declaration was observed as **eight parameters**:

1. `DWORD HandlerType`
2. `DWORD64 ImageBase`
3. `DWORD64 ControlPc`
4. `PRUNTIME_FUNCTION FunctionEntry`
5. `PCONTEXT ContextRecord`
6. `PVOID* HandlerData`
7. `PDWORD64 EstablisherFrame`
8. `PKNONVOLATILE_CONTEXT_POINTERS ContextPointers`

The old D.2 seven-argument call placed its EstablisherFrame pointer in the sixth slot, where the SDK declaration expects HandlerData, and placed ContextPointers in the seventh slot, where the SDK expects EstablisherFrame. The runner's diagnostic preserved the EstablisherFrame output-slot canary (`0x123456789ABCDEF0`) after the real API returned. The captured caller oracle therefore correctly failed; the previous permissive diagnostic was replaced with a strict success requirement.

The previous seven-argument assumption came from the prose note on the Microsoft Learn API page that HandlerData is not present on x64. That note conflicts with the selected SDK's actual `winnt.h` prototype. H.4.0 follows the concrete selected SDK declaration and Windows call-slot evidence. The diagnostic manifest now models HandlerData as a typed `PVOID_PTR` pointer-to-pointer, and the Stage0 D.2/D.3 emitters pass a bounded writable HandlerData slot before EstablisherFrame and ContextPointers. The expected outgoing call frame remains 64 bytes: 32-byte home area plus four 8-byte stack arguments.

**Qualification at the discovery head:** H.4.0-B stack-probe/unwind, H.4.0-B Runtime ABI, all H.4.0-C suites and D.1 passed on run 46252402647. D.2 correctly failed its strict caller-recovery assertion (9 passed, 1 failed); D.3 was skipped. This was a diagnostic discovery run, not D.2 acceptance.

**Current implementation state:** the manifest, D.2 and both D.3 call sites, planner regressions and D.1/D.2/D.3 test contracts have been updated to the eight-parameter SDK declaration. This follow-up source head still requires a fresh exact-head Windows run to prove that EstablisherFrame is written, caller RIP/RSP/RBP recover correctly, all seven nonvolatile GPRs restore across both nested transitions, and the inherited gates remain green. No H.4.0-D or final ABI acceptance is claimed.


## 10. D.2 exact-head Windows result - 2026-11-29

D.2 is **WINDOWS_TEST_PASSED** on exact source head `f78125f4ebfd0f6af5873e2735c296fcb7b68da6`:

- Pull-request run [46253310150](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46253310150): D.2 **11/11 PASS**.
- Push run [46253304468](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46253304468): D.2 **11/11 PASS** on the same SHA.
- H.4.0-B stack-probe/unwind **6/6 PASS**; runtime ABI **PASS**.
- H.4.0-C typed planner, generated calls and manifest-backed native-import marshalling **PASS**.
- D.1 **36/36 PASS**.
- Independent PE verification **PASS**.
- D.2 runtime markers demonstrate successful context capture and normalization, function lookup, loaded-image identity check, runtime-function/UNWIND_INFO validation, Windows virtual unwind return, unchanged live RSP, EstablisherFrame oracle, caller RIP/RSP/RBP comparison and intact guards.

The earlier D.2 STATUS_ACCESS_VIOLATION no longer reproduces on this exact head. The correction aligns the `RtlVirtualUnwind` call with the eight positional parameters read from the selected Windows SDK header, including a bounded `PVOID* HandlerData` output slot before `EstablisherFrame`. D.2 also uses a controlled body-state ControlPc/RSP and bounded writable storage for the HandlerData and ContextPointers outputs. The D.2 test now verifies caller recovery, not merely API return.

**Important evidence qualification:** the overall runs still conclude FAILURE because D.3 subsequently fails its nested runtime oracle (8 passed, 1 failed). Do not mark the full D. milestone, H.4.0-D or final ABI accepted from the D.2 pass. D.3/D.4/D.5 and mandatory H.4.0-E/H.4.0-F remain open.


## Authoritative handoff update - 2026-11-29 - D.5 exact-head and E kickoff

This addendum supersedes the older opening snapshot for D.4/D.5 current status; historical entries below remain part of the evidence trail.

| Milestone | Latest exact evidence | Current disposition |
|---|---|---|
| H.4.0-D.1 | Previously recorded exact-head Windows suite 36/36 | WINDOWS TEST PASSED |
| H.4.0-D.2 | Previously recorded exact-head Windows suite 11/11 | WINDOWS TEST PASSED |
| H.4.0-D.3 | Previously recorded exact-head Windows suite 18/18 | WINDOWS TEST PASSED |
| H.4.0-D.4 | PR #66 code/test head `53c1d07c64aa4831dffe913d7820ddf02af15e66`; run [#46278049806](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46278049806); 11/11 | WINDOWS TEST PASSED ON CANDIDATE |
| H.4.0-D.5 | Current head `f830cbccb8ede41566bac9d4aa1ad582692819e9`; push [#46280385942](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46280385942) and PR [#46280391409](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46280391409); D.5 11/11 | EXACT-HEAD WINDOWS CI PASSED |

D.5 log evidence confirms the far/scaled frame unwind markers in order, values `[601,602,603,604,1,701,702,703,704,1]`, decoded .xdata frame sizes `[4400,548384,17184]`, the compiler-generated `__sharnou_chkstk` helper outside all .pdata entries, and rejection of truncated exception-directory, unsupported UNWIND_INFO-version and out-of-section RUNTIME_FUNCTION negatives. The same PR run passed D.1 36/36, D.2 11/11, D.3 18/18 and D.4 11/11 plus H.4.0-B/C inherited gates.

PR #66 (D.4) is OPEN / UNMERGED / ready for review. PR #67 (D.5) is OPEN / UNMERGED / draft. No merge or final H.4.0-D acceptance is implied by the D.5 workflow alone; the PR dependency/stack must be reviewed in order.

H.4.0-E is now tracked by issue [#68](https://github.com/Sharnou/Sharnou-Compiler/issues/68), with its design at `Docs/DGA-GFX-0.5H.4.0-E-BASELINE-PROVENANCE-AND-COMPARISON.md` and pinned evidence-state manifest at `Tests/BaselineProvenance/evidence.v1.json`. The M1-M6 raw ZIP (expected SHA-256 `0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164`) and original sidecar (expected SHA-256 `61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9`) are not materialized. R25-R4 ZIP (expected SHA-256 `CA01AEACB2E35C6E8039E58F15202A01399DAEA3E0A24E7B4D357772C8EF1274`) is identified by its release-body attachment but its raw bytes have not been materialized for this milestone. Therefore archive provenance, cross-archive comparison, and exact-head Windows PowerShell 5.1 baseline replay remain NOT RUN / BLOCKED.

**Current disposition:** H.4.0-D.5 exact-head Windows CI passed; H.4.0-E design is recorded but blocked on source artifact acquisition; H.4.0-F is not started; final ABI acceptance is not claimed.


## H.4.0-E evidence addendum - raw source archives now verified - 2026-11-29

The exact original M1-M6 and R25-R4 ZIP byte streams were found in the user Library and verified independently:
- M1-M6 archive: 95,939 bytes; SHA-256 0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164.
- M1-M6 embedded SHA256SUMS sidecar: Sharnou-Compiler-Milestone6/SHA256SUMS.txt; 12,820 bytes; SHA-256 61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9; all 125 sidecar rows matched 125 source members with no discrepancy.
- R25-R4 archive: 1,526,590 bytes; SHA-256 CA01AEACB2E35C6E8039E58F15202A01399DAEA3E0A24E7B4D357772C8EF1274; 611 entries; CRC PASS.

Independent path/content comparison: DIFFERENT, not equivalent. The M1-M6 archive contains 126 files, R25-R4 611; 111 shared files are byte-identical, 15 shared files differ, no M1-M6-only paths, and 485 R25-R4-only paths. Differences include frozen regression scripts, the unsupported syntax fixture, and the PE verifier source. The M1-M6 negative if fixture was changed to elif in R25-R4. The archives remain separately identified.

The original M6 historical compiler's import-table gate remains FAILED. A corrected Fix1 replay report says 83/83, but its source-to-result hash binding and exact invocation are incomplete; this does not establish an owner-approved compiler baseline.

The E.1 auditor now supports an embedded sidecar path/root-prefix and has a synthetic embedded-sidecar positive/negative test. Exact-head Windows PowerShell 5.1 qualification is still pending; earlier runs failed at the synthetic E.1 step and must not be reported as passing. The 83-case source-suite replay against the current H.4 candidate is also NOT RUN.

Current disposition: original archive bytes and M1-M6 sidecar hash/member verification PASS in independent byte-level review; cross-archive classification DIFFERENT; exact-head Windows PowerShell 5.1 auditor and 83-case replay pending; H.4.0-F not started.


## H.4.0-E.2 handoff - Windows real archive attestation - 2026-11-29

H.4.0-E.2 is tracked by [issue #71](https://github.com/Sharnou/Sharnou-Compiler/issues/71) and designed in `Docs/DGA-GFX-0.5H.4.0-E.2-WINDOWS-REAL-ARCHIVE-ATTESTATION.md`. Its evidence inputs are pinned in `Tests/BaselineProvenance/windows-real-archive-evidence.v1.json`.

The E.1.1 scalar-Count assertion has been fixed at commit `949f2248914ba57523d4abe94081a51dc7286c84`; exact-head Windows push [#46286859735](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46286859735) and PR [#46286864143](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46286864143) were still IN_PROGRESS at the time of this handoff. The previous exact-head E.1 run failed at the PowerShell test harness cardinality assertion; the current result is not yet known and must not be described as passed.

The original M1-M6 and R25-R4 ZIP byte streams and sidecar are present in the working evidence package. Package name `H4.0-E-Archive-Evidence-Package-20261129.zip`, size 1,639,853 bytes, SHA-256 `6e9e7e496e2ac718234c6688108a1534f8828098e6517d546817ad0d638f6be6`. M1-M6 original ZIP SHA-256 `0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164`; internal sidecar SHA-256 `61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9`; R25-R4 archive SHA-256 `CA01AEACB2E35C6E8039E58F15202A01399DAEA3E0A24E7B4D357772C8EF1274`.

Independent raw-byte review verifies M1-M6 sidecar 125/125 and classifies the two archives as DIFFERENT (111 same shared / 15 changed shared / 485 R25-only / 0 M1-only). E.2 still needs to reproduce these results in Windows PowerShell 5.1. The Windows runner requires a stable URL for the evidence package; it cannot consume the local ChatGPT /mnt/data path. The package must be attached to issue #71 or put at an owner-controlled HTTPS location before an E.2 CI execution can be claimed.

E.3 exact-head M1-M6 83-case execution has not run. E.4 historical M6 failure/Fix1 provenance adjudication has not started. H.4.0-F remains NOT STARTED; final ABI acceptance is not claimed.


## E.1.2 qualification addendum - inventory root-prefix metadata

The E.1.1 exact-head Windows runs [#46286864143](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46286864143) and [#46286859735](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46286859735) failed after the scalar Count assertion was repaired. The new failure was a missing `audit.pathRootPrefix` field expected by the root-prefix comparison test.

The module now emits `audit.pathRootPrefix` on each inventory object at exact commit `bfe73f4cedb59231e9814fc1bf21daff6ba3a17a`. Exact-head Windows runs [#46287574946](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46287574946) and [#46287579663](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46287579663) are in progress. No E.1 acceptance is claimed until both results and the E.1 suite logs are inspected.

E.2 real-archive Windows provenance remains blocked on E.1.2 PASS and stable Windows-runner access to the pinned evidence package. E.3 83-case replay and E.4 historical M6/Fix1 adjudication are not run. H.4.0-F remains not started.


## E.1.2 / E.2 current gate reconciliation - 2026-11-29

E.1.2 is now exact-head Windows qualified on source SHA `bfe73f4cedb59231e9814fc1bf21daff6ba3a17a`:

- Push run [46287574946](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46287574946): SUCCESS.
- PR run [46287579663](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46287579663): SUCCESS.
- H.4.0-E.1 synthetic archive auditor: 48/48 on each run.

The E.2 candidate includes a Windows PowerShell 5.1 intake runner and complete comparison checks, but has not yet been exact-head Windows qualified. The original evidence package has been materialized and independently re-hashed in the working environment (1,639,853 bytes; SHA-256 `6e9e7e496e2ac718234c6688108a1534f8828098e6517d546817ad0d638f6be6`). This local byte check is not a GitHub Actions Windows download.

E.2's actual archive execution remains blocked because the manifest has no owner-controlled immutable HTTPS package URL or allowed-host entry. The workflow therefore skips the real archive audit and report upload until those values are pinned. No Windows real-archive sidecar or inventory result is claimed.

E.3 original M1-M6 83-case replay and E.4 historical M6/Fix1 adjudication remain NOT STARTED. H.4.0-F remains **CLOSED / NOT STARTED**. No final ABI/foundation acceptance follows from E.1.2 alone.
