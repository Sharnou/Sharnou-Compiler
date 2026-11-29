# H.4.0-E.3 - Original M1-M6 83-case Windows replay

Date: 2026-11-29  
Repository: `Sharnou/Sharnou-Compiler`  
Tracking issue: [#71](https://github.com/Sharnou/Sharnou-Compiler/issues/71)  
Implementation candidate: PR #72, draft and unmerged.

## Objective

Replay the original M1-M6 regression contract on 64-bit Windows PowerShell 5.1 using the exact original archive, original five suite drivers, original compiler and original PE verifier. This is a historical reproducibility observation using the archived toolchain, not a compiler-baseline approval and not a repair of the historical M6 failure.

## Immutable inputs

- Evidence package: 1,639,853 bytes; SHA-256 `6e9e7e496e2ac718234c6688108a1534f8828098e6517d546817ad0d638f6be6`.
- Original M1-M6 archive: 95,939 bytes; SHA-256 `0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164`.
- Original embedded sidecar: 12,820 bytes; SHA-256 `61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9`; 125 rows.
- Original archive inventory: 126 regular files.
- Archived original compiler SHA-256: `ddd8ba8a0d791c0562c0f0425342451457bbb2fe9cb2cc097436065becd258e9`.
- Archived original verifier SHA-256: `613593ce105c3cb7ab892d6d9182f83e7070e85cdcd04478a10b525a7680eb80`.

The E.3 runner does not invoke the archived Build.ps1, Run.ps1, Dev.ps1 or Test.ps1 orchestration wrappers. It does execute the original archived compiler to build Examples/Hello.sharnou as the prerequisite for the original PE-verifier suite; that compiler invokes the original archived PE verifier during post-write validation. It then invokes the five identified regression drivers after the original archive digest, sidecar and all 126 extracted member hashes pass.

## Frozen suite contract

| Suite | Original driver | Expected cases |
|---|---|---:|
| Stage 2 | Tests/Test-Stage2.ps1, via isolated Stage 2 adapter | 25 |
| Stage 4 | Tests/Test-Stage4.ps1 | 20 |
| PE verifier | Tests/Test-PEVerifier.ps1 | 4 |
| Stage 5 | Tests/Test-Stage5.ps1 | 25 |
| Stage 6 | Tests/Test-Stage6.ps1 | 9 |
| **Total** | | **83** |

The five drivers are also frozen by their exact archive-derived SHA-256 values:

| Original driver | SHA-256 |
|---|---|
| `Tests/Test-Stage2.ps1` | `8735426e7ce1f27137827a726b245ea78f9aac0262fa1410db73a5fa43a0f891` |
| `Tests/Test-Stage4.ps1` | `f9ab791ed8fedb298f3cbff5ebd55f7904c1fa3cabb72fe1da368e91821b1eb5` |
| `Tests/Test-PEVerifier.ps1` | `9d198cffc664205a8755af0f9b487cf9678a3984b27b25db07febd9650bc2848` |
| `Tests/Test-Stage5.ps1` | `19ab99ec45d5f71527d5b8fc65b26430c89c1585cbe40487e8f92df7b4c71d6b` |
| `Tests/Test-Stage6.ps1` | `5f7a0ab63f6947ae98d872682fb60302c60103770576a18f39de604000dd25f0` |

Each driver runs in its own bounded Windows PowerShell 5.1 process. The runner captures stdout, stderr, process exit code, every PASS/FAIL/SKIP case line and the driver's declared summary. A suite is accepted only when its parsed case count and summary agree with the contract, its case names are unique, its explicit success marker occurs exactly once, its process exits zero, and it has no failure, skip or timeout. The overall gate is exactly 83 executed, 83 passed, zero failed and zero skipped.

## Original suite fidelity

All five regression drivers execute byte-identically to the versions in the original M1-M6 archive. Stage 2 is not patched or redirected. Its original `if (1)` negative fixture remains unchanged and is judged by the original compiler. The E.3 execution copy includes the exact 126 archive members after each extracted member hash has been verified; a second complete hash pass proves the execution copy is byte-identical before any tests run.

The Stage 2, Stage 4, PE verifier, Stage 5 and Stage 6 runner scripts are each pinned by their archive-derived SHA-256. No alternate test driver, transformed fixture, compatibility adapter, R25-R4 runner or Fix1 material is accepted as a substitute.

## Original compiler and executable provenance

The original M1-M6 compiler `Stage0/SharnouCompiler.ps1` is pinned to SHA-256 `ddd8ba8a0d791c0562c0f0425342451457bbb2fe9cb2cc097436065becd258e9` and the original PE verifier `Tools/SharnouPEVerify.ps1` is pinned to SHA-256 `613593ce105c3cb7ab892d6d9182f83e7070e85cdcd04478a10b525a7680eb80`. E.3 executes these exact archived scripts from the byte-verified execution tree. The same archived compiler builds `Examples/Hello.sharnou` as the prerequisite for the original four-case PE verifier suite; all five suites compile or verify against this original toolchain.

The current H.4 compiler, current PE verifier, and current H.4 ABI modules are not overlaid, not executed, and not used as a fallback. The archived all-in-one build/run/development/test wrappers are also not executed: only the five original suite drivers are invoked individually by the E.3 harness. All PE outputs produced by the original compiler/test runs are retained with byte length and SHA-256. The original compiler and verifier source hashes are recorded as both archive and execution-tree identities, and both are marked executed.

## Same-run dependency and evidence

E.3 runs only after the E.2 real-archive step succeeds. It consumes the M1-M6 archive path exported by that same E.2 process, verifies the E.2 run manifest binds to the same workflow ID, branch and checkout SHA, and checks the immutable outer evidence-package digest/size, the E.2 archive-audit module and runner hashes, the E.2 intake-runner hash, and every E.2 output SHA-256 against the current same-commit checkout and output files. It then independently repeats the pinned M1-M6 archive and embedded-sidecar verification, extracts to a pristine tree, verifies every file, and creates and re-hashes a byte-identical execution-tree copy before invoking any original tool or test runner.

The E.3 artifact contains the original archive inventory, 126-member extraction hashes, 126-file byte-identical execution-tree-copy report, pristine-tree immutability results, original compiler/verifier and five original runner hashes, one result per test case, suite stdout/stderr, original-compiler Hello prebuild logs, generated PE inventory and hashes, E.2 dependency hashes, replay tool hashes, and a versioned run manifest. A failure report is emitted on every post-output-directory failure. A failed, incomplete or skipped suite cannot be promoted to PASS.

## Historical boundary and acceptance

The original M6 import-table gate remains `FAILED_PRESERVED`. The separate Fix1 compatibility replay is not used as a substitute and does not resolve E.4. E.3 does not choose or authorize a compiler baseline. E.4 remains a separate owner adjudication of historical M6, Fix1 evidence, runner/compiler/verifier provenance and baseline choice. H.4.0-F remains closed until E.1-E.4 are accepted.

**Implementation status:** original-toolchain replay code and workflow integration prepared; exact-head Windows qualification pending. No E.3 case result is claimed before the Windows workflow and independent artifact inspection.


## E.3 preflight assertion repair - 2026-11-29

The first exact-head E.3 candidate run \`46312335487\` completed the inherited H.1-H.4.0-D.5 matrix, E.1 55/55, and E.2 preflight successfully. It then failed in the new E.3 source preflight before the E.2 package publication gate or real-archive replay. The failing assertion searched for the literal token \`original_archive_bytes_modified=$false\` inside a double-quoted PowerShell string; PowerShell expanded \`$false\` to \`False\`, so the assertion tested a different string than intended.

The fix uses a single-quoted literal token, stored in \`$archiveInvariantToken\`, and adds explicit checks for the original compiler and PE-verifier paths. This is a preflight test defect, not an archive/test/compiler execution failure. No original M1-M6 test was run in the failed attempt, no archive was modified, and no 83/83 result is inferred. E.3 remains pending until the fresh exact-head Windows run and artifact inspection.


## E.3.1 import-descriptor forensic capture

The first exact-head E.3 Windows replay on commit ae872aef6f12ccd8c899f4df57d2377606178bc3 failed before the PE-verifier suite could execute: the original compiler's Hello prerequisite build was rejected by the archived verifier with `Import descriptor has a missing name or IAT`. The run executed 79 of 83 cases: 36 passed, 43 failed, and the four PE-verifier cases were blocked by the missing Hello.exe prerequisite. The original compiler, verifier and five suite drivers matched their archive-derived SHA-256 pins; the original archive was not modified. No malformed PE was retained because the archived compiler deletes its output in the validation catch block.

E.3.1 uses an isolated diagnostic path. It validates same-run E.2 binding and original archive identity, extracts only the original compiler, verifier and Hello source, and patches exactly one cleanup catch in a diagnostic-only compiler copy. The untouched archived verifier still performs the rejection. A bounds-checked independent PE32+ parser records section mappings, descriptor fields and raw bytes, DLL strings, lookup/IAT thunk tables, import and IAT directory ranges and their overlap. The rejected PE and diagnostic compiler copy are retained in a separate evidence artifact; the original archive/compiler/verifier are not modified.

The source-layout hypothesis is that eight import descriptors occupy .idata+0x00 through .idata+0x9F, while the third IAT begins at .idata+0xA0 and overwrites the required null descriptor. The import directory size is 0xB4 and the IAT directory starts at .idata+0x70, suggesting 0x44 bytes of overlap. This remains a hypothesis until retained PE bytes independently establish the exact raw fields and ranges. E.3.1 is forensic capture only; E.3.2 must be a separate repair after artifact inspection. E.4 and H.4.0-F remain blocked.

**E.3.1 implementation status:** workflow-integrated; exact-head Windows execution and independent artifact inspection pending. No forensic PASS or compiler repair is claimed.
