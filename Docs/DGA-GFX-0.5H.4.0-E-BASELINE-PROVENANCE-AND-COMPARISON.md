# H.4.0-E - Frozen Baseline Provenance and Archive Comparison

**Tracking issue:** [#68](https://github.com/Sharnou/Sharnou-Compiler/issues/68)  
**Parent qualification track:** H.4.0-D  
**Parent branch:** `devagent-h4-d5-leaf-large-frame-20261129`  
**Parent exact head:** `f830cbccb8ede41566bac9d4aa1ad582692819e9`  
**Windows exact-head runs:** [push #46280385942](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46280385942) and [PR #46280391409](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46280391409), both SUCCESS  
**E branch:** `devagent-h4-e-baseline-provenance-20261129`  
**Entry state:** DESIGN RECORDED / SOURCE-ARTIFACT ACQUISITION BLOCKED / COMPARISON NOT RUN

## 1. Objective and dependency

H.4.0-E proves the provenance of the exact frozen M1-M6 83-case test baseline and compares it with the distinct R25-R4 archive. This is an evidence milestone, not a compiler code-generation milestone.

The 83-case inventory count is not an identity proof. Two archives can each contain 83 tests while differing in test scripts, fixtures, expected outputs, tool sources, path inventory, or packaging. The two baselines must remain separately named and separately qualified until their exact members have been compared.

H.4.0-E is a mandatory dependency of H.4.0-F. Neither H.4.0-D's real OS-unwind qualification nor the green D.5 Windows workflow closes baseline provenance or final ABI acceptance.

## 2. Entry evidence and exact identities

### 2.1 M1-M6 source package

The M1-M6 candidate records the following pinned values:

| Item | Pinned identity | Current evidence state |
|---|---|---|
| Original archive | `Sharnou-Compiler-Milestone6-D3D11-Release.zip`, SHA-256 `0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164`, 95,939 bytes | Identity recorded; raw ZIP not materialized in this branch/workspace |
| Original sidecar | `SHA256SUMS.txt`, SHA-256 `61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9` | Digest recorded; sidecar bytes not obtained |
| Embedded payload | `M6-83Cases.payload.json.gz`, SHA-256 `3dd1d7417874159c0bc625edbbc1e8cee1ae7d8a6ea42f30b4dd80ba92102748`, 15,129 bytes | Payload object is identified on PR #17; it is not the original ZIP |
| Payload members | 88 files | Candidate bundle inventory only; not an independent source-manifest verification |
| Test inventory | Stage 2 25, Stage 4 20, PE verifier 4, Stage 5 25, Stage 6 9 = 83 | Counts recorded; byte-level archive provenance remains open |

PR #17's `Tests/BaselineM6/manifest.json` explicitly records `members_verified_against_original_sha256_manifest: false`. Its runner validates the compressed payload hash and member hashes carried inside that payload, but does not load and verify the original `SHA256SUMS.txt`. A member list whose hashes are supplied by the same untrusted payload is not an independent chain of provenance.

The payload's Git blob on PR #17's pinned candidate commit `3272a095dd697541f7f3fd4d0a6636178028b8ca` is `d2c1faa72e702d0575ac1623d89b56c087edddb8`. Preserve this candidate identity as a separate input. Do not represent it as the original M1-M6 archive.

### 2.2 R25-R4 source package

The separate R25-R4 baseline is identified as follows:

| Item | Pinned identity | Current evidence state |
|---|---|---|
| Tag | `v0.2.0-R25-R4` | Resolved to release metadata |
| Tag target commit | `0c623a4ea3e0f909f88abc1c532eba190d19ba82` | Recorded |
| Release ID | `432623815` | Retrieved from GitHub release metadata |
| Canonical attachment | `Sharnou-Milestone7D2-R25-R4-ManifestCount-Fix-Reissued.zip` | Release-body attachment link identified; not materialized here |
| Alternate owner-declared filename | `Sharnou-Milestone7D2-R25-R4-ManifestCountCorrected-Candidate.zip` | Alias only; do not treat it as a distinct archive |
| ZIP SHA-256 | `CA01AEACB2E35C6E8039E58F15202A01399DAEA3E0A24E7B4D357772C8EF1274` | Recorded in issue #1; re-hash exact bytes during E |
| ZIP size / entries | 1,526,590 bytes / 611 entries | Recorded in issue #1; independently recheck |
| Duplicate names / CRC | Zero duplicate names / CRC PASS | Recorded in issue #1; independently recheck |

The release API reported zero formal assets and `immutable=false`; the ZIP is linked from the release body. The release tag, release title, and filename are not substitutes for the exact attachment bytes. The archive must be materialized from the canonical owner-approved attachment URL and independently hashed. Do not amend or replace the R25-R4 tag or release.

## 3. Source acquisition gate

The following three byte streams are mandatory inputs:

1. Original M1-M6 ZIP.
2. Original M1-M6 `SHA256SUMS.txt` sidecar.
3. R25-R4 ZIP.

For each input, record the retrieval URL, UTC retrieval timestamp, filename as received, byte length, SHA-256, and provenance/evidence source. The exact archive hashes above are immutable expectations.

If any source byte stream is unavailable, stop at BLOCKED. Do not rebuild a ZIP from extracted files, regenerate a checksum sidecar, infer an archive from a compressed JSON payload, or relax a pinned digest. A reconstructed container is a new artifact, not the historical archive.

## 4. Deterministic audit architecture

Implement the audit in Windows PowerShell 5.1 and .NET Framework APIs already available on the supported runner. No external ZIP utility, compiler, package, Python, Node.js, MSVC, Clang, or external linker is permitted.

### 4.1 Archive identity and ZIP safety

Before extracting any member:

- Hash the complete raw archive and require the pinned SHA-256 and byte length.
- Parse the central directory and record every entry, including directory entries and original entry name.
- Reject duplicate exact names and Windows case-insensitive path collisions.
- Reject rooted/UNC/drive-qualified paths, `..` traversal, empty path components where ambiguous, alternate data streams, invalid path characters, reserved device names, symlink/reparse-point entries, malformed offsets, truncated local headers, overlapping entry data and inconsistent central-directory metadata.
- Verify CRC-32 by streaming each uncompressed entry; CRC is an additional structural check, not a substitute for SHA-256.
- Extract only into a fresh temporary directory whose canonical full path is checked before each write. Never follow links. Do not execute extracted binaries.

The parser must use checked arithmetic for all offset/length computations and enforce configurable upper bounds for entry count, individual expanded entry size, total expanded size and path length. Limits must be explicit in the evidence report, not silently inferred from host memory.

### 4.2 M1-M6 sidecar verification

- Verify the original sidecar bytes against SHA-256 `61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9`.
- Parse its defined format strictly. Reject malformed digest fields, duplicate names, path aliases, unlisted archive members and sidecar entries missing from the archive.
- Hash each original archive member's raw uncompressed bytes and require an exact sidecar match.
- Cross-check the original archive member set and bytes against the 88-member compressed JSON payload, but treat the payload as a second independent candidate input, not as the authority for the original ZIP.
- Record any intentionally excluded archive metadata or directory entries separately. Do not omit source files from the inventory.

### 4.3 Canonical inventory

Generate one deterministic JSON inventory per archive. Each file record must contain:

- Original entry name and normalized relative path.
- Case-sensitive path and Windows case-fold key.
- Entry type and file-role classification.
- Uncompressed byte length.
- SHA-256 of raw uncompressed bytes.
- ZIP CRC-32 and archive ordinal.
- Source archive SHA-256 and source-entry provenance.

Sort inventory output with ordinal path ordering. Preserve original spelling; normalization is for comparison only and must not erase case collisions or path aliases.

### 4.4 Comparison and classification

The report must enumerate:

- Paths present in both archives with byte-identical content.
- Paths present in both archives with different content.
- M1-M6-only paths.
- R25-R4-only paths.
- Duplicate/case-fold collision and path-normalization findings.
- Differences in suite scripts, fixtures, expected outputs, compiler/verifier sources, examples, documentation, metadata and packaging.

Classification:

- **IDENTICAL:** normalized path inventories are identical and every corresponding raw member SHA-256 is equal.
- **EQUIVALENT-CANDIDATE:** all test scripts, fixtures, test inputs, expected outputs and tool/compiler sources in the declared baseline scope are byte-identical; remaining differences are completely enumerated packaging/documentation-only entries. This is a provisional machine finding and requires explicit owner review.
- **DIFFERENT:** any test, fixture, expected output, or relevant compiler/verifier/test-runner source differs, or required paths are missing.
- **BLOCKED:** source archive/sidecar is unavailable, hash/integrity fails, or the input inventory cannot be established safely.

Never infer equivalence from a shared test count, a common filename, a common archive tag, or a successful execution result.

## 5. Compatibility adapter isolation

The historical Stage 2 suite predates Stage 7A's `if` support. The existing compatibility adjustment must remain a separately generated temporary adapter and fixture. It must not modify the pristine archive, extracted source files, sidecar, payload, or canonical inventory.

The report must show both:
- Frozen source inventory and hashes, unchanged.
- Generated compatibility adapter's source hash, transformation rule, target case, and execution result.

No test may pass merely because a frozen negative case was deleted, skipped, renamed, or reclassified without a pinned and reviewable compatibility rule.

## 6. Windows 5.1 regression replay gate

Only after both archives and the M1-M6 original sidecar pass provenance checks:

- Replay the exact M1-M6 83-case suite on 64-bit Windows PowerShell 5.1 against the current H.4 candidate head.
- Keep the distinct R25-R4 83-case execution record separate; do not substitute its run for M1-M6.
- Capture suite-level stdout, stderr, exit code, test counts, skip counts, compiler SHA-256, PE-verifier SHA-256, test-script SHA-256 values, operating-system build, PowerShell version, branch, exact commit SHA and workflow run/job identity.
- Require exactly 83 executed, 83 passed, 0 failed and 0 skipped.
- Execute each suite as a separate checked process or isolated script invocation so one suite cannot mask another's failure.
- No executable discovered inside either ZIP may be executed. The validated PowerShell test harness may compile fresh PE outputs using the current Sharnou bootstrap and run those newly generated test programs under the existing approved Windows workflow.

A green run against a candidate payload is not archive provenance. A provenance report is not a Windows runtime replay. Both are required and separately recorded.

## 7. Synthetic adversarial test matrix

Before processing historical artifacts, qualify the ZIP/manifest auditor with deterministic synthetic fixtures:

1. Valid one-file and multi-file archives.
2. Exact duplicate entry names.
3. Case-only duplicate paths.
4. Rooted, UNC, drive-qualified, traversal and alternate-data-stream paths.
5. Reserved Windows device names and invalid path components.
6. Symlink/reparse-point entry and unsafe extraction target.
7. Truncated local header, truncated data, invalid central-directory offsets and overlapping entries.
8. CRC mismatch and raw-member SHA mismatch.
9. Invalid SHA256SUMS syntax, uppercase/lowercase digest handling, duplicate sidecar entry, missing member, and unlisted member.
10. Payload digest mismatch and payload-vs-source-member mismatch.
11. Archive with harmless metadata-only differences and archive with changed test/fixture bytes.
12. Excessive entry count, individual expanded size, aggregate expansion size and path length.

Each adversarial test must prove fail-closed behavior and no write outside the temporary root. The suite must run on Windows PowerShell 5.1; no static-only result may be described as native qualification.

## 8. H.4.0-F handoff

H.4.0-F is the final ABI/foundation acceptance milestone. It must consume:

- H.4.0-B/C typed-call planner and import evidence.
- H.4.0-D.1-D.5 exact-head Windows OS unwind evidence.
- H.4.0-E original archive/member provenance and explicit M1-M6/R25-R4 comparison classification.
- The selected Windows SDK and CRT evidence resolving the eight-position `RtlVirtualUnwind` call contract, including the `HandlerData` prose discrepancy.
- Final PE import-table authority, ABI subset/unsupported-type inventory, source/test/compiler/verifier hashes and all inherited regression evidence.

H.4.0-F must not silently resolve an unresolved provenance classification, omit a failed baseline, broaden supported ABI types without tests, or accept a PR based only on a stale workflow run.

## 9. Security and scope limits

H.4.0-E is a read/verify/compare/replay task. It adds no compiler instruction or ABI feature, new DLL import, network runtime API, TLS capability, inference runtime, model-controlled command execution, process broker, service, privilege change, or release authority.

Do not merge PRs #66, #67, or this E branch automatically. Keep D.5's inherited D.4 implementation and all previous Windows tests unchanged. Any source or runner alteration must be separately reviewed and tested.

## 10. Current status and next action

- D.5 code/test commit `a62a0bfe86a26608ef7db24166add16aae4c097d`: D.5 11/11 on Windows run [#46280024224](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46280024224).
- Latest D.5 head `f830cbccb8ede41566bac9d4aa1ad582692819e9`: exact-head push run [#46280385942](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46280385942) and exact-head PR run [#46280391409](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46280391409), both SUCCESS. D.5 suite reports 11 passed, 0 failed; inherited D.1-D.4 and H.4.0-B/C gates passed in the PR job.
- D.4 PR #66 remains open/unmerged and marked ready for review.
- D.5 PR #67 remains open/unmerged and draft.
- M1-M6 raw ZIP and original SHA256SUMS bytes are not present on the D.5 branch.
- R25-R4 ZIP is identified through the release-body attachment, but raw bytes have not been materialized for this milestone.
- Cross-archive content comparison and exact-head 83-case provenance replay are NOT RUN.

**Current disposition: H.4.0-D.5 EXACT-HEAD WINDOWS QUALIFICATION PASSED. H.4.0-E DESIGN RECORDED, BLOCKED ON OWNER-APPROVED SOURCE ARTIFACT MATERIALIZATION. H.4.0-F NOT STARTED. FINAL ABI ACCEPTANCE NOT CLAIMED.**


## 11. H.4.0-E.1 implementation slice - deterministic archive auditor

The first code-bearing E increment now provides:

- `Tools/BaselineProvenance/SharnouBaselineArchiveAudit.psm1`: independent non-ZIP64 EOCD/central-directory/local-header parser, path validator, CRC-32 and SHA-256 member verifier, strict M1-M6 SHA256SUMS sidecar parser, deterministic inventory builder, and full path/content inventory comparator.
- `Tools/BaselineProvenance/Invoke-BaselineArchiveAudit.ps1`: inventory and comparison CLI. It accepts explicit expected archive/sidecar digests and sizes; it does not fetch or infer missing source archive bytes.
- `Tests/BaselineProvenance/Test-BaselineArchiveAudit.ps1`: synthetic positive/negative qualification fixtures for valid ZIP/sidecar intake, pinned archive/sidecar mismatch, missing/duplicate sidecar entries, unsafe Windows paths, duplicate and case-folded ZIP member paths, CRC corruption, truncation, unsupported compression, symlink entries, local/central filename mismatch, inventory identity, and documentation-vs-test source classification.
- The existing Windows workflow now includes an H.4.0-E.1 test step and runs on the E branch and E PR base. The job retains the inherited H.1-H.4.0-D gates.

The auditor is read-only with respect to source archives. It hashes each source archive before parsing, reads central directory metadata without extracting, streams each member through the ZIP library under strict byte/entry limits, checks the decompressed byte count and CRC-32, and independently computes member SHA-256. It rejects ZIP64, multi-disk, encrypted, masked, unsupported compression, unsafe paths, duplicate/case-insensitive collisions, reparse/symlink entries, malformed local/central references, overlapping local-record ranges, and invalid sidecar accounting. It does not execute any archive member and does not extract files.

**Implementation evidence boundary:** source code and synthetic tests are present, but the E.1 exact-head Windows runs must complete before the implementation is labelled WINDOWS CI PASS. The real M1-M6 archive, original sidecar, and R25-R4 attachment remain unmaterialized in this branch. Therefore no historical archive provenance, archive comparison, or 83-case replay is claimed. The PowerShell synthetic tests do not substitute for obtaining the exact historical source bytes.

The comparator validates both inventory documents and compares every file/directory path. It labels an archive pair IDENTICAL only when the complete path set and all member SHA-256 values match. Differences restricted to documentation/packaging metadata are only EQUIVALENT-CANDIDATE and require owner review. Any test, fixture, tool-source or other non-documentation difference is DIFFERENT. Equal suite totals are never used as evidence of equivalence.
