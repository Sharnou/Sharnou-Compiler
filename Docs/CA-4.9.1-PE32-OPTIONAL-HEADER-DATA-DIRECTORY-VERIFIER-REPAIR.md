# CA-4.9.1 - PE32+ Optional-Header and Data-Directory Verifier Repair

Status: Windows evidence-qualified on exact code head `2b0612277b6241e8d025a0205182a9cf216daaa7` (run `46473923079`); the final evidence record is preserved below.

## Scope

This is an isolated verifier-only repair based on CA-4.9 audit evidence. It changes `Tools/SharnouPEVerify.ps1`, adds a dedicated mutation regression driver, and wires that driver into the Windows workflow. It does not modify Stage0 emission, the frozen M1-M6 archive, the E.3.2 evidence, or ABI/compiler implementation.

## Implemented checks

- Verify the optional header is fully inside the file before reading its directory array.
- Compute complete physical directory slots from `SizeOfOptionalHeader`; reject `NumberOfRvaAndSizes` above that count before indexing.
- Retain the Stage0 PE32+ profile requirement for at least 16 entries and explicitly require exactly the standard 16-entry profile.
- Require Architecture (7) and Reserved (15) entries to be zero.
- Enforce GlobalPointer (8) Size=0 while accepting its valid nonzero RVA / zero Size representation; when nonzero in the Stage0 profile, also require the RVA to be inside SizeOfImage and resolve to a raw-backed byte.
- Require normal directory entries to use zero/zero or nonzero/nonzero pairs.
- Treat Security (4) as a file offset. Validate 8-byte offset alignment, widened file bounds, bounded WIN_CERTIFICATE headers, supported revision/nonzero type, and padded record lengths that exactly consume the declared directory size. After section parsing, reject certificate-table ranges that alias PE headers or section raw data. This is structural/framing validation, not Authenticode cryptographic verification.
- Fail closed with a named Stage0-profile diagnostic for nonzero unsupported directory types. This is not a claim that those directory types are universally invalid in PE/COFF.
- Validate each supported RVA directory's widened end, SizeOfImage bound, section mapping and raw backing.
- Preserve the existing detailed Import, IAT, Exception/unwind and Base Relocation checks. No blanket global data-directory overlap prohibition was added.

## Regression qualification

`Tests/PEVerifier/Test-OptionalHeaderDataDirectoryFullMutationMatrix.ps1` compiles a fresh Stage0 PE and emits `Build/CA491FullMutationMatrix/ca4-9-1-full-mutation-matrix.v1.json`. The matrix covers the clean baseline; directory counts below the Stage0 minimum, beyond physical slots, and beyond the Stage0 16-entry policy even when a 17th physical slot exists; an optional header below the required PE32+ minimum and one extending beyond the file; all 16 directory indices and both half-zero shapes (with the reserved and GlobalPointer exceptions); unsupported nonzero directory policy; GlobalPointer valid `.rdata` RVA, nonzero-Size rejection, and SizeOfImage-bound rejection; Security file-offset bounds/alignment, truncated/invalid/padded WIN_CERTIFICATE framing, header/section-raw-data aliasing, unique multi-certificate positive control, and duplicate revision/type rejection; plus per-directory RVA overflow, SizeOfImage-crossing, and raw-backing probes for each supported RVA directory (Import, Exception, Base Relocation, IAT), and the existing type-specific Import, Exception, Base Relocation, and IAT guard controls.

Every malformed candidate is passed only to the verifier and is never executed. Each case checks acceptance/rejection and, for rejection, the expected diagnostic. The JSON report binds the repository, exact commit, workflow run/attempt, Windows runner and PowerShell version, verifier/test-driver hashes, baseline PE identity/geometry/hash, and per-case SHA-256 values. It explicitly records that the frozen E.3.2 and historical M1-M6 references were not modified.

## Final Windows qualification record

- Tested code head: `2b0612277b6241e8d025a0205182a9cf216daaa7`.
- Windows workflow run: [46473923079](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46473923079), completed successfully.
- Dedicated artifact ID: `15403603305`.
- Artifact ZIP SHA-256: `7d95c80182c235628a45fbc89677f3f438144476385af7108dd0af1495dddbc1`.
- Report `ca4-9-1-full-mutation-matrix.v1.json`: 83 cases, 83 passed, 0 failed. Report SHA-256: `edb51a5c2a4be598c8ded64002d3a3a4c64735d44954cb7fd4a207a6ada56963`.
- All 83 case PE members were independently matched to their case-level SHA-256 records; there were no missing or unreported case files.
- The mandatory upload path `Build/CA491VerifierRepair` succeeded with `if-no-files-found: error`.
- Inherited H.4.0 qualification succeeded. E.3.2 Fix1 remains 83/83/0/0; the original M1-M6 historical replay remains 79/36/43/0 and its original import-table failure remains preserved.

CA-4.9.1 is accepted for this exact tested head only. PR #109 remains draft and unmerged; no default-branch promotion, baseline authorization, or release is implied.

## Qualification gate

The candidate is not accepted until the current exact branch head completes the Windows workflow, the `ca-4-9-1-verifier-repair-*` artifact is present, and its JSON report is downloaded and independently inspected. A green job without the expected artifact is insufficient. Inherited post-fix CA-2.2/CA-4.2/CA-4.4/CA-4.6/CA-4.8 checks, H.4.0 ABI/unwind checks, and E.3.2 evidence checks must also remain green.

The original M1-M6 replay is expected to preserve its historical 79 executed / 36 passed / 43 failed / 0 skipped disposition. The separate E.3.2 Fix1 candidate must continue to prove 83 executed / 83 passed / 0 failed / 0 skipped. These are distinct evidence tracks and must never be conflated.

No merge, default-branch change, frozen-baseline promotion, or release authorization is implied.
