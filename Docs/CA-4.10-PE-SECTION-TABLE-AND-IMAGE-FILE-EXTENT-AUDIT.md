# CA-4.10 — PE Section-Table Ordering and Image/File Extent Audit

**Mode:** audit-only; no compiler or verifier implementation changes.  
**Parent baseline:** CA-4.9.1 Windows-qualified verifier at `2ee8b570e9c6bbc6e943c7824108b23c16ba5754`.  
**Branch:** `devagent-ca410-section-table-audit-20261130`.  
**Issue:** [#103](https://github.com/Sharnou/Sharnou-Compiler/issues/103).

## Objective

Probe the remaining section-table ordering, section raw-file ordering, image/file extent, optional-header summary, COFF characteristic and DOS-to-PE header placement boundaries using a fresh compiler-generated AMD64 PE32+ image and the existing CA-4.9.1 verifier.

The audit deliberately separates:
- **PE/COFF structural requirements** documented by Microsoft;
- **Stage0 emitter-contract expectations** derived from the unmodified Stage0 output; and
- **legal or loader-context-dependent variants** that must be recorded as observations rather than called corrupt.

The audit is not a verifier repair. A confirmed gap is recorded with source and mutation hashes for a separate repair milestone.

## Existing invariants retained

Do not duplicate, weaken, or silently reinterpret checks already enforced by the parent verifier:
- six required Stage0 sections and AMD64 PE32+ shape;
- 4-KiB SectionAlignment and 0x200 FileAlignment;
- nonzero section raw/virtual sizes and Stage0 VirtualSize <= SizeOfRawData rule;
- file and image bounds for every section;
- raw and virtual section non-overlap;
- exact Stage0 RVA geometry and section permission contract;
- SizeOfHeaders equals the complete aligned PE header plus section table;
- SizeOfImage equals the final aligned section end;
- CA-4.9.1 data-directory, Security file-offset and supported RVA mapping rules.

## Mutation families

`Tests/PEVerifier/Test-SectionTableAndImageGeometryAudit.ps1` currently probes:

1. Section-table row ordering versus ascending section RVA, and section raw-data ordering versus RVA ordering. The raw-order case relocates all payloads while preserving their bytes and non-overlapping aligned extents, so a rejection cannot be explained by damaged code or metadata.
2. Duplicate section names, section-count deviations, and a declared optional-header length that fits the file but leaves the calculated section table truncated.
3. Per-section VirtualSize/RVA/SizeOfRawData/PointerToRawData boundary cases, raw-section overlap, raw pointer into headers, and a final raw extent crossing EOF.
4. SizeOfHeaders and SizeOfImage consistency.
5. COFF characteristics that conflict with the Stage0 relocation-enabled executable profile.
6. PE32+ optional-header reserved fields and summary fields. Expected SizeOfCode, SizeOfInitializedData, SizeOfUninitializedData and BaseOfCode are derived from the clean fixture's actual section headers and characteristics before mutation. PE32+ has no BaseOfData field; the audit does not fabricate one.
7. e_lfanew relocation controls: a valid 8-byte-aligned header relocation and an otherwise structurally consistent 4-byte-misaligned PE header.
8. A legal aligned raw-file gap, nonzero header slack and an unreferenced trailing overlay. These are accepted/observed controls; the audit does not equate slack or overlay bytes with section data.
9. A nonzero unrecomputed CheckSum and a GUI Subsystem variant are observations because their validity depends on loader context or represents a legal PE image variant.

Each case records expected policy/classification, actual verifier outcome and diagnostic, mutation rationale, changed byte offsets, baseline and mutated SHA-256, and byte lengths. The report binds the exact commit, workflow run, runner, PowerShell version, source hashes, and baseline PE geometry. The compiler and verifier hashes are checked before and after the audit.

## Standards interpretation

Microsoft's [PE Format specification](https://learn.microsoft.com/en-us/windows/win32/debug/pe-format) describes the PE header as aligned on an 8-byte boundary. It also requires image section VAs to be assigned in ascending order and adjacent at SectionAlignment, and says section data and the section-table entries must appear in RVA order. These are tested separately: a record-order mutation keeps each section definition intact; the raw-data-order mutation keeps the original section payloads intact.

The specification also documents that SizeOfRawData is FileAlignment-rounded, PointerToRawData is FileAlignment-aligned, SizeOfImage is a SectionAlignment multiple, SizeOfHeaders is the rounded size of the headers, and Win32VersionValue/LoaderFlags are reserved fields that must be zero. The checksum is not universally required to be recomputed for every ordinary EXE: loader checksum validation is context-dependent. An overlay or nonzero unused header padding is not automatically treated as corruption by this audit.

## Acceptance and disposition

- The clean Stage0 baseline and legal positive controls must be accepted; failure of a positive control invalidates the audit harness.
- For expected-reject cases, unexpected verifier acceptance or a diagnostic mismatch is recorded as an audit finding, not hidden by changing the expectation after observing the outcome.
- An unexpected acceptance is a confirmed candidate verifier gap, not an automatic repair. Validate the relevant PE/COFF rule and Stage0 profile semantics, then open a separate CA-4.10.1 repair PR.
- `OBSERVE` cases are never promoted to universal rejection requirements based only on a Stage0 preference.
- `Tools/SharnouPEVerify.ps1` and `Stage0/SharnouCompiler.ps1` are immutable during this audit.
- The full inherited CA-2.2, CA-4.2/4.4/4.6/4.8, CA-4.9.1, H.4.0 and E.3.2 gates must pass on the exact tested head.
- Preserve the frozen E.3.2 Fix1 reference at 83/83/0/0 and the separate historical M1–M6 replay at 79/36/43/0. Neither is rewritten by CA-4.10.

## Evidence artifact

Expected artifact:
`ca-4-10-section-table-audit-<commit>.zip`

Expected report:
`Build/CA410SectionTableAudit/ca-4-10-section-table-and-image-geometry-audit.v1.json`

The artifact is not accepted until the exact-head Windows run completes, the ZIP digest is checked, the report is bound to that head/run, all PE members are present, and per-case hashes/outcomes are independently inspected.
