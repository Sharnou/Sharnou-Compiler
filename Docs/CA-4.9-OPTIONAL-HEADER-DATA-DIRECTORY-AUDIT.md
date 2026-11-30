# CA-4.9 - PE32+ Optional-Header and Data-Directory Integrity Audit

**Status: AUDIT HARNESS IMPLEMENTED; EXACT-HEAD WINDOWS QUALIFICATION PENDING.**  
Audit branch: `devagent-ca4-optional-header-audit-20261130`  
Parent candidate branch: `devagent-ca4-imagebase-fix-20261130`  
Tracking issue: [#102](https://github.com/Sharnou/Sharnou-Compiler/issues/102).

## Prerequisite gate

The CA-4.8 candidate branch head `d56ec19bfe8857542958480ba32a449d0e4b5a2a` completed both Windows workflows successfully:

- PR workflow [46447862049](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46447862049) - SUCCESS.
- Push workflow [46447847044](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46447847044) - SUCCESS.

Both ran inherited CA-4.2, CA-4.4, CA-4.6 and CA-4.8 verifier gates, H.4.0-B/C/D, and the E.3.2 final evidence gate without failed job steps. The same-run E.3.2 artifact [15392823096](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46447847044/artifacts/15392823096) is 120,758 bytes; ZIP SHA-256 `2897897c1e90cf9b938080caca6f88180e48fe6a42a34b6b900065365694756e`. Its manifest binds commit `d56ec19bfe8857542958480ba32a449d0e4b5a2a` and run `46447847044`, and records exactly 83 executed / 83 passed / 0 failed / 0 skipped.

## Initial binary reconnaissance

The immediately preceding Windows CA-4.8 artifact provided a compiler-generated baseline PE with these values:

- AMD64 PE32+, six sections, `SizeOfOptionalHeader = 0xF0`, `NumberOfRvaAndSizes = 16`, `SizeOfImage = 0x7000`.
- Nonzero directories: Import `(RVA 0x3680, size 0xF0)`; Exception `(0x5000, 0x0C)`; Base Relocation `(0x4000, 0x0C)`; IAT `(0x3070, 0x160)`.
- The other twelve directory entries were zero in that captured compiler output, including Security.
- Sections: .text `(RVA 0x1000, VirtualSize 0x404, RawSize 0x600)`; .rdata `(0x2000, 0x3B, 0x200)`; .idata `(0x3000, 0xC00, 0xC00)`; .reloc `(0x4000, 0x0C, 0x200)`; .pdata `(0x5000, 0x0C, 0x200)`; .xdata `(0x6000, 0x0C, 0x200)`.

These are reconnaissance values from the prior artifact, not hard-coded substitutes for the fresh baseline. The Windows audit recaptures all directory and section fields from a newly emitted PE and records the new baseline hashes.

## Static verifier surface reviewed

The current verifier:
- requires AMD64 PE32+ and a minimum optional-header size of 240 bytes;
- requires `NumberOfRvaAndSizes >= 16`;
- directly consumes and bounds the Import, Exception, Base Relocation, and IAT directories;
- does not currently enumerate or validate all other directory entries.

This is a source-level observation only. It is not itself a claim that a malformed image has passed. In particular, the Security directory must be treated specially: its address field is a file offset, not an RVA, and must never be passed to generic RVA-to-section mapping.

## Audit implementation

`Tests/PEVerifier/Test-OptionalHeaderDataDirectoryAudit.ps1` is an audit-only runner. It compiles a fresh PE using the existing Stage0 compiler and runs the unchanged PE verifier on independent disposable copies.

The machine-readable report records:
- full optional-header size, byte extent and SHA-256;
- NumberOfRvaAndSizes and all 16 directory index/name/address/size pairs;
- the complete nonzero-directory set and any nonzero entries outside the observed Stage0 output profile;
- each mutation's rationale, expected classification, verifier acceptance, rejection diagnostic, raw file size, SHA-256 and changed file offsets;
- Stage0 compiler, verifier, fixture and test-source hashes before/after;
- exact branch, commit, workflow run/attempt and Windows/PowerShell metadata;
- a report round-trip check binding the serialized counters to observed results.

### Mutation families

1. Both one-field half-zero pair states for each of all 16 directory entries.
2. NumberOfRvaAndSizes below 16 (existing guard control), and a count larger than the slots physically declared by SizeOfOptionalHeader.
3. SizeOfOptionalHeader truncated before the standard 16-entry PE32+ table (existing guard control).
4. Nonzero unsupported directories using a known raw-backed .text RVA, to distinguish unsupported-profile handling from simple pointer bounds.
5. Export-directory overlap with Import, an extent crossing SizeOfImage, a 32-bit RVA-plus-size overflow, and an RVA in the unmapped gap after .text raw data.
6. Security directory file-offset out-of-file and overflow candidates.
7. A positive Security file-offset control with an appended, bounded WIN_CERTIFICATE framing record located beyond SizeOfImage. Its payload is synthetic and no cryptographic signature validation is claimed.
8. Existing Import, Exception, Base Relocation and IAT bounds as explicit diagnostic guard controls.

The audit never executes malformed PEs. An invalid candidate accepted by the unchanged verifier is recorded as a finding; the audit does not patch the verifier. Known existing guards must continue to reject their controls with the expected diagnostics, and the bounded Security file-offset positive control must remain accepted.

## Windows acceptance and scope controls

The exact-head Windows workflow must:
- accept the clean Stage0 baseline;
- finish the full mutation matrix and upload `Build/CA49OptionalHeaderAudit`;
- show zero failures of the known existing guard controls;
- accept the structurally bounded Security file-offset positive control;
- prove Stage0 compiler, verifier, fixture and test source hashes unchanged;
- rerun CA-4.2, CA-4.4, CA-4.6 and CA-4.8 plus H.4.0-B/C/D and E.3.2 at exactly 83/83;
- preserve the original M1-M6 replay separately at 79 executed / 36 passed / 43 failed / 0 skipped.

Only Windows observation determines whether a candidate mutation is accepted. If one or more invalid Stage0-profile mutations are accepted, the audit report will identify them and the next step will be a separate, narrowly scoped CA-4.9 verifier repair PR. CA-4.9 itself remains audit-only.

No compiler, PE verifier, historical archive, sidecar, frozen suite driver, E.3.2 reference, default branch, baseline authorization, or release is changed by this milestone.
