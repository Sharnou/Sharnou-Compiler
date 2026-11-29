# H.4.0-E.2 - Windows PowerShell 5.1 Real-Archive Attestation

**Tracking issue:** [#71](https://github.com/Sharnou/Sharnou-Compiler/issues/71)  
**Parent E branch:** devagent-h4-e-baseline-provenance-20261129  
**Parent observed head:** 949f2248914ba57523d4abe94081a51dc7286c84  
**E.1.1 repair:** 949f2248914ba57523d4abe94081a51dc7286c84  
**Exact-head E.1.1 Windows runs:** push [#46286859735](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46286859735) and PR [#46286864143](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46286864143), both IN PROGRESS when this design was recorded  
**E.2 branch:** devagent-h4-e2-windows-real-archive-audit-20261129  
**Disposition:** DESIGN CREATED / BLOCKED ON WINDOWS E.1.1 PASS AND EVIDENCE-PACKAGE INTAKE

## 1. Objective

Use the existing Sharnou PowerShell archive auditor on the exact original M1-M6 and R25-R4 archive byte streams under 64-bit Windows PowerShell 5.1. Reproduce the previously completed independent raw-byte inventories and content comparison within the Windows qualification environment.

E.2 is distinct from E.1 synthetic ZIP parser/sidecar adversarial testing, E.3 execution of the 83 M1-M6 frozen regression cases, E.4 reconciliation of historical compiler/test evidence and owner-approved baseline selection, and H.4.0-F final ABI/foundation acceptance.

Do not claim E.2 complete because the Python raw-byte comparison already exists. Windows PowerShell must execute the actual repository module/CLI and generate its own reports.

## 2. Entry gates

1. H.4.0-E.1.1 must pass on an exact branch head. The strict-mode collection-count fix currently exists in PR #69 commit 949f2248914ba57523d4abe94081a51dc7286c84, but its exact-head Windows push/PR workflows were still IN PROGRESS at issue creation. Do not infer a result.
2. Preserve the E.1 synthetic test suite and inherited H.1-H.4.0-D test matrix. Do not modify D.1-D.5 or lower any gate.
3. Materialize the owner-reviewed evidence package into the Windows runner using a verifiable, immutable input URL or a repository-hosted file. The workflow must not reference the ChatGPT container's /mnt/data path; that path is not present on GitHub-hosted Windows runners.
4. Pin the evidence-package byte length and SHA-256 before opening it. Reject unavailable URLs, changed package bytes, content-length mismatch, redirected/ambiguous source identity, and hash mismatch.

## 3. Immutable input manifest

Prepared package:
- Filename: H4.0-E-Archive-Evidence-Package-20261129.zip
- Size: 1,639,853 bytes
- SHA-256: 6e9e7e496e2ac718234c6688108a1534f8828098e6517d546817ad0d638f6be6

Package contains the exact original inputs and evidence:
- M1-M6 ZIP: 95,939 bytes; SHA-256 0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164.
- M1-M6 original embedded sidecar: 12,820 bytes; SHA-256 61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9.
- R25-R4 ZIP: 1,526,590 bytes; SHA-256 CA01AEACB2E35C6E8039E58F15202A01399DAEA3E0A24E7B4D357772C8EF1274.
- Supplementary inventories and comparison reports.

The package is already available in the current ChatGPT working area as a downloadable artifact, but a GitHub Actions runner cannot read that local path. Attach the package to issue #71 or place it at an owner-controlled stable HTTPS location. Once the download URL exists, record it in the E.2 evidence manifest and use it as a pinned input. Do not invent a URL or substitute a repository-generated source archive.

## 4. Windows runner intake requirements

Implement a dedicated script such as Tests/BaselineProvenance/Test-H4RealArchiveQualification.ps1 or an equivalent wrapper that:

1. Requires a configured evidence-package URL and expected SHA-256/size; fail closed when either is absent.
2. Downloads with an explicit finite timeout, rejects non-HTTPS transport, and records the final URL and redirect chain. The final URL host must match the configured host allowlist.
3. Writes to a new temporary directory using CreateNew semantics; never overwrites an existing path.
4. Checks package bytes, size, SHA-256 and ZIP integrity before processing members.
5. Uses bounded ZIP enumeration and path safety checks for the outer package. Reject duplicate/case-folded names, rooted/traversal paths, ADS, device names, links, oversized entries and aggregate expansion overflow.
6. Extracts only the three pinned input files and supplementary JSON/Markdown reports into a canonical temporary root. No file may be written outside that root.
7. Confirms inner archive SHA-256/length before passing either source to the archive auditor.
8. Invokes Tools/BaselineProvenance/Run-H4BaselineProvenance.ps1 under 64-bit Windows PowerShell 5.1 with fresh output directories.
9. Captures stdout/stderr, script exit code, branch, exact HEAD, Windows build, PowerShell version, runner identity, package/archive/tool hashes and output inventory/report hashes.
10. Uploads reports as a workflow artifact with an engineering-evidence retention period. The archive package itself should not be re-published as a generated executable or release artifact.

## 5. Expected Windows archive-audit result

The E.2 Windows parser must independently verify:

### M1-M6 original archive
- Raw archive SHA-256: 0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164.
- Raw size: 95,939 bytes.
- 126 regular file entries.
- Internal sidecar path: Sharnou-Compiler-Milestone6/SHA256SUMS.txt.
- Internal sidecar SHA-256: 61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9.
- 125 sidecar rows; exactly 125/125 non-sidecar members verified.
- Malformed, duplicate, missing, unlisted and mismatching member counts all zero.

### R25-R4 archive
- Raw SHA-256: CA01AEACB2E35C6E8039E58F15202A01399DAEA3E0A24E7B4D357772C8EF1274.
- Raw size: 1,526,590 bytes.
- 611 regular file entries.
- Zero duplicate names.
- CRC and decompression PASS.

### Cross-archive comparison
Expected independent comparison:
- Classification: DIFFERENT.
- M1-M6 files: 126.
- R25-R4 files: 611.
- Common paths: 126.
- Byte-identical shared files: 111.
- Changed shared paths: 15.
- M1-M6-only paths: 0.
- R25-R4-only paths: 485.

The Windows-generated complete inventories must be compared against the supplementary reports by exact normalized path, byte length and SHA-256. Counts alone are not adequate. Any discrepancy in path normalization, role classification, missing paths or hashes is an E.2 failure requiring investigation.

The 15 known changed shared paths include the historical runners, Tests/Negative/UnsupportedSyntax.sharnou, and Tools/SharnouPEVerify.ps1. Their semantic differences mean the archives are not equivalent. Do not merge their contents or replace M1-M6 with R25-R4.

## 6. Deliverables

- Windows PowerShell 5.1 evidence-package intake and audit runner.
- Versioned machine-readable run manifest with URL, package hash, input archive hashes, PowerShell/Windows version, branch/head, tool hashes, exit codes and artifact hashes.
- Windows-generated M1-M6 and R25-R4 inventories.
- Windows-generated 125/125 M1-M6 sidecar verification report.
- Windows-generated full comparison report and explicit DIFFERENT disposition.
- CI artifact links and exact-head run/job IDs.
- Updates to H.4.0-E ledger, AI session state and issue register.

## 7. Fail-closed and security constraints

- Do not execute any executable, script or compiler discovered inside either ZIP. The auditor reads and hashes; it never launches archive members.
- No network destinations outside the configured single download host. Avoid a generic web fetch abstraction or model-controlled URL.
- No unbounded redirect, archive size, entry count, individual expansion or aggregate expansion.
- No write outside the new temporary workspace.
- No Expand-Archive call on unverified bytes.
- No mutation of pristine ZIP bytes, original sidecar, inventory source files or expected historical test sources.
- No change to compiler ABI, code generation, D.1-D.5, TLS/network permissions, inference, process broker or R5 security work.
- No default-branch merge, release or owner baseline acceptance is implied by a green E.2 archive-audit workflow.

## 8. Downstream sequence

E.3 will replay the original M1-M6 83-case source suite against the current H.4 candidate under Windows PowerShell 5.1. It must preserve every source archive member byte-for-byte; any Stage 7A compatibility transformation is an explicitly hashed, separately generated temporary adapter. Acceptance is exactly 83 executed, 83 passed, 0 failed, 0 skipped. Preserve the original M6 compiler import-table failure as historical evidence and keep the Fix1/compatibility replay separate.

E.4 will reconcile the historical M6 failure, Fix1 evidence, current H.4 compiler/verifier identity and owner-approved baseline selection. Only after E.1 through E.4 can H.4.0-F perform final ABI/foundation acceptance.

## 9. Current state

- Original M1-M6 and R25-R4 raw archive byte streams have been independently hashed in the working environment.
- Original embedded M1-M6 sidecar verification passed 125/125 in the independent byte-level audit.
- Independent cross-archive classification is DIFFERENT (111 byte-identical shared / 15 changed shared / 485 R25-R4-only / 0 M1-M6-only).
- The exact-head Windows E.1.1 synthetic qualification run on 949f2248914ba57523d4abe94081a51dc7286c84 was still IN PROGRESS at the time this E.2 design was created.
- No Windows PowerShell 5.1 real archive audit has run.
- No M1-M6 83-case replay against current H.4 has run.
- H.4.0-F has not started.

**Disposition: E.2 DESIGN READY / IMPLEMENTATION BLOCKED ON E.1.1 WINDOWS PASS AND OWNER-APPROVED EVIDENCE-PACKAGE DOWNLOAD URL.**


## E.1.2 qualification update - 2026-11-29

The E.1.1 Windows repair run exposed a second contract defect: the synthetic root-prefix assertion expected the normalized source prefix to be present in the serialized inventory audit metadata, but the module did not emit it.

The fix is committed on the E parent branch at `bfe73f4cedb59231e9814fc1bf21daff6ba3a17a`:
- `Tools/BaselineProvenance/SharnouBaselineArchiveAudit.psm1` now persists `audit.pathRootPrefix = $PathRootPrefix`.
- The field allows the comparator to independently check each original archive path against the configured prefix and derive a canonical comparison path. It does not alter raw archive bytes, sidecar hashes, member hashes or CRC verification.

Exact-head Windows qualification is now running on that E.1.2 code commit:
- Push run [#46287574946](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46287574946).
- PR run [#46287579663](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46287579663).

Both were IN_PROGRESS when this addendum was written. No E.1 pass is claimed. The E.2 real-archive run remains blocked on this E.1.2 exact-head Windows result and a stable evidence-package URL reachable by GitHub Actions.


## E.1.2 exact-head Windows qualification - final result - 2026-11-29

The E.1.2 source commit is `bfe73f4cedb59231e9814fc1bf21daff6ba3a17a`. Both exact-head Windows workflows completed successfully on that same SHA:

- Push run [#46287574946](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46287574946): SUCCESS.
- PR run [#46287579663](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46287579663): SUCCESS.
- Both completed the inherited H.1/H.2/H.3, DGA-GFX, H.4.0-B/C and D.1-D.5 matrix.
- Both reported H.4.0-E.1 synthetic archive provenance tests: 48 passed, 0 failed.

**E.1.2 is WINDOWS QUALIFIED.** This supersedes the prior in-progress statements above. The E.1.2 correction is the inventory metadata field `audit.pathRootPrefix`; the exact-head evidence is limited to synthetic auditor qualification and the inherited gates. It does not constitute execution against the two original archive byte streams.

## E.2 implementation candidate - immutable input remains the only entry blocker

The E.2 execution path is now implemented on branch `devagent-h4-e2-windows-real-archive-audit-20261129`:

- `Tools/BaselineProvenance/Invoke-H4EvidencePackage.ps1` performs pinned HTTPS intake, strict package identity checks, bounded outer-ZIP enumeration/extraction, original sidecar identity checks, invokes the repository's Windows PowerShell archive auditor in a separate PowerShell 5.1 process, and compares complete path/length/SHA-256/CRC/role/compression inventories against the supplementary reference records.
- `Tests/BaselineProvenance/Test-H4EvidencePackagePreflight.ps1` checks the E.1.2 predecessor pin, package digest/size pins, E.2 fail-closed contracts and H.4.0-F closure.
- The workflow runs the E.2 preflight on the candidate branch. The real archive audit and evidence-artifact upload are skipped unless both an immutable package URL and exact host allow-list are recorded in the versioned manifest.
- The real runner rejects redirects, proxies, non-HTTPS transport, credentials, content-length mismatch, hash mismatch, unexpected ZIP members, unsafe paths, duplicate/case-folded paths, links, excessive expansion and inventory discrepancies. It never executes archive members.

The exact evidence package is present in the ChatGPT Library and was materialized for byte-level confirmation in this engineering session:

- Filename: `H4.0-E-Archive-Evidence-Package-20261129.zip`.
- Size: 1,639,853 bytes.
- SHA-256: `6e9e7e496e2ac718234c6688108a1534f8828098e6517d546817ad0d638f6be6`.
- Outer ZIP: 10 entries; CRC/decompression integrity check PASS.

This does **not** make the package available to GitHub Actions. The versioned manifest intentionally still records `package_download_url = NOT_PROVIDED` and an empty host allow-list. The GitHub-hosted Windows runner cannot read the ChatGPT Library or the model's local `/mnt/data` path.

### Current authoritative disposition

- E.1.2: **WINDOWS QUALIFIED**.
- E.2 intake implementation: **PRESENT ON DRAFT FEATURE BRANCH; EXACT-HEAD WINDOWS CI PENDING**.
- E.2 real archive execution: **BLOCKED ON IMMUTABLE OWNER-CONTROLLED HTTPS PUBLICATION**.
- E.3 original M1-M6 83-case replay: NOT STARTED.
- E.4 historical M6/Fix1 provenance adjudication: NOT STARTED.
- H.4.0-F: **CLOSED / NOT STARTED**.

No E.2 archive audit pass, report artifact, E acceptance, baseline authorization, merge, release or H.4.0-F permission is claimed by this implementation candidate.


## E.2.1 - HTTP media-type neutralization and byte-identity intake remediation - 2026-11-29

**Triggering exact-head candidate:** `4c64286a2d1ee0dcc55298ad6727ea2bcbc39f4d`  
**Windows push run:** [#46297160512](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46297160512)  
**Windows PR run:** [#46297165443](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46297165443)

Both workflows completed the inherited H.1/H.2/H.3, DGA-GFX, H.4.0-B/C/D.1-D.5 and E.1 synthetic suites. E.1 reported 48 passed, 0 failed. The E.2 package preflight and package-publication gates passed. The real-archive intake then failed at the response Content-Type allow-list check.

The code order establishes that the server returned HTTP 200, the final response URI matched the explicitly approved redirected URI, and Content-Length equalled the pinned package length: each check occurred before the Content-Type rejection. The response stream was **not** consumed, the package SHA-256 was **not** computed in Windows, the outer ZIP was **not** opened, and neither original archive was audited. The exact MIME value was not captured in the job log and is intentionally not guessed.

### Root cause

The intake runner treated the server's Content-Type header as an identity/security gate. This was over-constrained. The HTTP media type is transport metadata and is not a trustworthy substitute for the pinned file identity. The correct fail-closed identity chain is: HTTPS and redirect policy -> HTTP 200 -> exact Content-Length -> bounded byte download -> exact SHA-256 -> only then ZIP parsing and member validation.

### E.2.1 implementation requirements

1. Remove the strict MIME allow-list as a rejection condition.
2. Normalize and record the media type without persisting arbitrary header parameters.
3. Preserve HTTP status, TLS 1.2, certificate revocation checking, bounded redirect count, exact source/target host checks, no credentials/cookies, Content-Length and maximum-byte bounds.
4. Verify the exact pinned package SHA-256 before opening the outer ZIP.
5. Record final download host and redirect count, but never record the signed redirect query/URL.
6. Emit a machine-readable failure report on any post-output-directory failure, including the failure phase and booleans for body-download completion, SHA-256 verification, outer ZIP opening and archive-auditor start.
7. Extend Windows PowerShell 5.1 preflight tests to prove MIME metadata cannot gate intake and that the SHA-256 gate textually precedes ZIP opening.
8. Re-run the complete inherited regression matrix on one exact candidate SHA in both push and PR workflows.

### E.2.1 acceptance

- Exact-head Windows push and PR workflows both succeed.
- E.2 preflight passes.
- Downloaded package has exactly 1,639,853 bytes and SHA-256 `6e9e7e496e2ac718234c6688108a1534f8828098e6517d546817ad0d638f6be6`.
- The package ZIP is opened only after that digest passes.
- The actual Windows archive auditor completes M1-M6 (126 files, original sidecar 125/125), R25-R4 (611 files), and exact DIFFERENT comparison (126 common, 111 identical, 15 changed, 0 M1-M6-only, 485 R25-R4-only).
- The full Windows evidence artifact exists and is downloadable.
- No archive member executes.

**Current disposition:** E.2.1 remediation implemented in a new candidate commit; exact-head Windows requalification pending. E.2 remains NOT PASSED until the real archive evidence and reports pass review. E.3/E.4 remain NOT STARTED; H.4.0-F remains CLOSED.


### E.2.1.1 - failure-report output ownership guard

A final source review added an explicit `$outputDirectoryCreated` latch. The failure reporter may write `H4-E2-failure-report.v1.json` only after the current invocation has successfully created its fresh output directory. If the requested output directory already existed, the fail-closed "refuse overwrite" branch must not write into or alter that pre-existing directory. The preflight contract now checks both the latch and the catch condition. This guard is part of E.2.1 acceptance.


## E.2.1.2 - Preflight state synchronization correction - 2026-11-29

Candidate `17fae47f4f363008f199ebd06fb06bc7f93ddbc1` failed both exact-head Windows push/PR workflows [#46298155738](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46298155738) and [#46298162300](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46298162300) at the final E.2 preflight assertion, after the E.1 48/48 synthetic suite passed. The runner's MIME-neutral changes and SHA-before-ZIP ordering were not executed because preflight stopped first.

Root cause: the manifest's `evidence_state.e2_windows_audit` was set to `RETRY_PENDING_CONTENT_TYPE_NEUTRALIZATION`, while the preflight contract intentionally required `READY_FOR_EXACT_HEAD_WINDOWS_EXECUTION`. This was a state synchronization defect, not an archive, TLS, or package-content failure.

The corrective manifest-only commit `f552208acfeb40383a07fa02984a6e73ee02ef76` restores `READY_FOR_EXACT_HEAD_WINDOWS_EXECUTION` while keeping the previous attempt recorded separately in `last_attempt`. It leaves package/hash verification and all real archive audit results pending. Exact-head Windows push [#46298594336](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46298594336) and PR [#46298598806](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46298598806) are queued/in progress; no result is inferred.

**Disposition:** E.2.1 remains awaiting exact-head Windows qualification. E.2 remains NOT PASSED. E.3/E.4 NOT STARTED. H.4.0-F CLOSED.


## E.2.1.4 - Manifest-bound outer package member limits - 2026-11-29

The parser correction allowed the exact-head PR workflow to pass the E.2 intake preflight, package-publication gate and E.1 synthetic archive suite. The Windows runner then downloaded the evidence package, verified its exact 1,639,853-byte length and SHA-256 (6e9e7e496e2ac718234c6688108a1534f8828098e6517d546817ad0d638f6be6), and opened only the outer evidence-package ZIP.

The failure report from run [#46299152969](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46299152969) identifies the next defect precisely: the outer ZIP member Archives/Sharnou-Milestone7D2-R25-R4-ManifestCount-Fix-Reissued.zip expands to its pinned 1,526,590 bytes, while the generic per-member extraction ceiling was 600,000 bytes. The runner failed closed at OUTER_PACKAGE_ZIP_VALIDATION. The original archive auditor was not started; neither original archive was opened by the auditor and no archive member was executed.

The 682-byte Windows failure artifact is h4-0-e2-windows-archive-evidence-c889a11b2c9b6b4a234f30a8de391b599d3d741f; its SHA-256 is fb56a35ceca78216095733e23e3626229270d83ed3c343b80502d4153d66c5ec. It records package_body_download_completed=true, package_sha256_verified=true, outer_package_zip_opened=true, and windows_archive_audit_started=false. The workflow executed against PR merge ref refs/pull/72/merge with checkout commit c889a11b2c9b6b4a234f30a8de391b599d3d741f, containing PR head c842d1c7bd560305dc7360562a13f58e6506967c.

Corrective source changes:
- Pin exact expected lengths for M1-M6 (95,939 bytes), the embedded sidecar (12,820 bytes), and R25-R4 (1,526,590 bytes) from the versioned manifest.
- Use exact equality checks for those three package members.
- Retain the conservative 600,000-byte default for supplementary report members.
- Apply each validated per-path limit again during extraction.
- Preserve the 3,000,000-byte aggregate expanded-size ceiling, compression-ratio limit, exact ten-member allow-list, path safety checks, no-overwrite behavior, outer package hash-before-ZIP ordering and no-execution rule.
- Extend Windows preflight assertions to pin all three nested member lengths and verify the path-specific extraction bound.

This is an intake-envelope correction only. It does not change the evidence package, original archive bytes, expected inventory, comparison oracle or historical baseline.

**Disposition:** outer package byte identity and SHA-256 are verified on Windows for run #46299152969. E.2 real-archive audit remains NOT PASSED. E.3/E.4 remain NOT STARTED. H.4.0-F remains CLOSED. A fresh Windows workflow on the updated PR candidate must pass before downstream archive inspection can begin.


## H.4.0-E.2 acceptance and E.3 implementation handoff - 2026-11-29

E.2 is accepted on exact candidate head `8f3c281eee24ccc9564216a31a70edb024020b99`. The Windows push workflow run [46304342502](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46304342502) and PR workflow run [46304347716](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46304347716) both succeeded. The exact-head push artifact is ID `15327492786`, 130,953 bytes, SHA-256 `2d8ac71e1b7403791aa3a2cc4253e284987b0009f1804d9c616906f382cdbe73`. Its manifest, inventory, sidecar, comparison arrays, stdout/stderr and output hashes were independently inspected; 40 validation checks passed.

The Windows PowerShell 5.1 audit reproduced the pinned M1-M6 archive (95,939 bytes; SHA-256 `0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164`; 126 files), its embedded original sidecar (12,820 bytes; SHA-256 `61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9`; 125/125 verified), and R25-R4 (1,526,590 bytes; SHA-256 `ca01aeacb2e35c6e8039e58f15202a01399daea3e0a24e7b4d357772c8ef1274`; 611 files). Comparison remains DIFFERENT: 126 common paths, 111 identical, 15 changed, zero M1-M6-only and 485 R25-R4-only. This acceptance supersedes prior E.2 pending wording in this document. It does not authorize archive replacement or alter the original M6 historical import-table failure.

E.3 is now implemented as a separate Windows replay stage. Its five suite contracts are Stage 2 (25), Stage 4 (20), PE verifier (4), Stage 5 (25), and Stage 6 (9), totaling exactly 83. The workflow passes the exact M1-M6 archive path from the successful E.2 intake into E.3 in the same Windows job. E.3 independently binds to the same workflow run, branch and checkout SHA, rechecks every E.2 output hash, and repeats the original archive sidecar/member checks before extraction.

The original archive is extracted into a pristine evidence tree and copied to a separate disposable execution tree. Every one of the 126 files is SHA-256 checked in the pristine extraction and again in the execution copy before tests run. The original compiler (`Stage0/SharnouCompiler.ps1`, SHA-256 `ddd8ba8a0d791c0562c0f0425342451457bbb2fe9cb2cc097436065becd258e9`) and original PE verifier (`Tools/SharnouPEVerify.ps1`, SHA-256 `613593ce105c3cb7ab892d6d9182f83e7070e85cdcd04478a10b525a7680eb80`) are executed from that byte-verified execution tree. All five original test drivers are executed unmodified and hash-bound to their original archive bytes. Stage 2 retains its original `if (1)` negative fixture; no compatibility adapter, transformed runner, current H.4 compiler/verifier, R25-R4 toolchain or Fix1 material is substituted. The archived one-shot build/run/development/test wrappers are not invoked; E.3 calls the original compiler directly for its Hello PE-verifier prerequisite and then runs the five original suite drivers individually.

E.3 acceptance requires five complete summaries, all 83 individual case records, 83 passed, zero failed, zero skipped, zero timeouts, successful Hello prebuild with the pinned original M1-M6 compiler for the PE-verifier prerequisite, and exact-head Windows evidence with all original runner/compiler/verifier hashes and generated PE hashes. The historical M6 import-table failure remains `FAILED_PRESERVED`; the separate Fix1 report is not substituted. E.3 implementation is committed for exact-head Windows qualification; no 83/83 result is claimed until that workflow completes and its artifact is independently inspected. E.4 remains NOT STARTED and H.4.0-F remains CLOSED_NOT_STARTED. PR #72 remains draft, open and unmerged.
