# CA-4.9.3 - Stage0 Import-Descriptor Binding and Forwarder Metadata Audit

**Status: audit candidate; Windows qualification pending. Audit-only.**

## Parent qualification

CA-4.9.2 is evidence-qualified on exact head `12cd5d4e4390164dc31414cf2873be4de56dd639`. This branch is created directly from that qualified head. CA-4.9.1's 83-case matrix and CA-4.9.2's 17-case matrix must remain independently rerun as inherited gates.

The frozen E.3.2 Fix1 reference remains 83/83/0/0. The original M1-M6 replay remains 79/36/43/0 with its original import-table failure preserved. These are separate evidence tracks.

## Finding to investigate

The current Stage0 PE verifier parses each non-null `IMAGE_IMPORT_DESCRIPTOR` and uses `OriginalFirstThunk`, `Name`, and `FirstThunk`, but does not inspect the descriptor's `TimeDateStamp` or `ForwarderChain` fields. It checks those fields only when identifying the all-zero null descriptor terminator.

The Stage0 emitter's observed import profile is an unbound set of five reviewed Windows DLLs; the Bound Import data-directory entry is unsupported by the current Stage0 profile. This makes the two metadata fields a focused audit target. It does **not** justify claiming that nonzero values are universally invalid in PE/COFF: a timestamp can describe bound-import metadata and ForwarderChain has documented forwarder semantics, including the no-forwarders sentinel.

## Audit questions

1. Does the current verifier accept nonzero `TimeDateStamp` values in otherwise valid non-null Stage0 descriptors?
2. Does it accept nonzero `ForwarderChain` values, including 1 and `0xFFFFFFFF`?
3. Are those values present in any baseline descriptor, or are they only accepted after isolated mutation?
4. Do the existing null-terminator guards still reject nonzero timestamp and forwarder fields in the terminator?
5. Can each observed result be tied to a fresh Stage0 PE, one-DWORD mutation, exact source hashes, and an independently reproducible Windows run?

## Mutation protocol

`Tests/PEVerifier/Test-ImportDescriptorMetadataAudit.ps1` compiles a fresh Stage0 image, verifies the clean baseline, bounds the Import Directory inside .idata, enumerates each descriptor through its null terminator, and makes independent copies.

For every non-null descriptor it mutates only:
- `TimeDateStamp` to 1 and `0xFFFFFFFF`;
- `ForwarderChain` to 1 and `0xFFFFFFFF`.

It also mutates each of those fields in the null descriptor as a guard control. Every candidate is passed only to the unchanged verifier and is never executed. The test proves that all differing bytes are confined to the selected four-byte DWORD field and that its before/after values match the requested mutation. A DWORD value of 1 written over zero changes only one byte in the file-level diff; it is still a single four-byte field mutation. The report records each PE's SHA-256, target DWORD offset and before/after values, changed byte offsets, actual acceptance, diagnostic, descriptor index and original metadata values, baseline geometry, exact commit/run, Windows runner, PowerShell version, and hashes of compiler/verifier/fixture/test driver.

The probe values are observations, not universal invalidity assertions. The only mandatory rejection expectations are the existing all-zero terminator controls.

## Acceptance gates

- Exact-head Windows PowerShell 5.1 workflow completes successfully.
- Clean Stage0 baseline passes the unchanged verifier.
- Every descriptor is bounded by the declared Import Directory; a null terminator exists within the directory.
- Every probe targets exactly one four-byte DWORD field; all changed bytes must remain inside that field, and the requested DWORD before/after values must be independently checked. The byte-level diff may contain between one and four changed bytes. Every mutated PE is retained in the artifact.
- Both null-terminator metadata controls reject with the expected stable diagnostic.
- Dedicated artifact is uploaded from `Build/CA493ImportDescriptorMetadata` with `if-no-files-found: error`.
- Independently inspect the report and ZIP: exact commit/run, all case members, no missing/extra case PE, and every PE SHA-256 matches the report.
- CA-4.9.1 83/83 and CA-4.9.2 17/17 inherited mutation artifacts pass.
- All inherited CA-2.2, CA-4.2/4.4/4.6/4.8, H.1/H.2/H.3, DGA-GFX, H.4.0 ABI/unwind and provenance gates remain green.
- E.3.2 Fix1 remains 83/83/0/0; original M1-M6 remains separately 79/36/43/0 and `FAILED_PRESERVED`.

## Decision rule

This milestone is an audit, not a repair. If the unchanged verifier accepts nonzero metadata, report the exact per-descriptor evidence and classify it as a Stage0-profile policy question. Do not label it a universal PE-format defect. Any repair must be a separately scoped CA-4.9.4 candidate with normative references, explicit Stage0 policy, clean positive control, per-field negative controls, exact-head Windows qualification, and unchanged historical evidence.

No Stage0/compiler/verifier source, archived executable, frozen baseline, original historical evidence, default branch, or release artifact is modified by this audit. No merge, promotion, baseline replacement, or release is authorized.
