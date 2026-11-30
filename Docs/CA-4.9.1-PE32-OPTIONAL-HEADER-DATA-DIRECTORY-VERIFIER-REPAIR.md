# CA-4.9.1 - PE32+ Optional-Header and Data-Directory Verifier Repair

Status: implementation candidate; Windows qualification pending.

## Scope

This is an isolated verifier-only repair based on CA-4.9 audit evidence. It changes `Tools/SharnouPEVerify.ps1`, adds a dedicated mutation regression driver, and wires that driver into the Windows workflow. It does not modify Stage0 emission, the frozen M1-M6 archive, the E.3.2 evidence, or ABI/compiler implementation.

## Implemented checks

- Verify the optional header is fully inside the file before reading its directory array.
- Compute complete physical directory slots from `SizeOfOptionalHeader`; reject `NumberOfRvaAndSizes` above that count before indexing.
- Retain the Stage0 PE32+ profile requirement for at least 16 entries and explicitly require exactly the standard 16-entry profile.
- Require Architecture (7) and Reserved (15) entries to be zero.
- Enforce GlobalPointer (8) Size=0 while accepting its valid nonzero RVA / zero Size representation.
- Require normal directory entries to use zero/zero or nonzero/nonzero pairs.
- Treat Security (4) as a file offset. Validate 8-byte offset alignment, widened file bounds, bounded WIN_CERTIFICATE headers, supported revision/nonzero type, and padded record lengths that exactly consume the declared directory size. This is framing validation, not Authenticode cryptographic verification.
- Fail closed with a named Stage0-profile diagnostic for nonzero unsupported directory types. This is not a claim that those directory types are universally invalid in PE/COFF.
- Validate each supported RVA directory's widened end, SizeOfImage bound, section mapping and raw backing.
- Preserve the existing detailed Import, IAT, Exception/unwind and Base Relocation checks. No blanket global data-directory overlap prohibition was added.

## Regression qualification

`Tests/PEVerifier/Test-OptionalHeaderDataDirectoryRepair.ps1` compiles a fresh Stage0 PE and tests the clean baseline, physical-slot count overflow, both reserved slots, GlobalPointer size and valid encoding, unsupported Resource/Export entries, Import half-zero state, Exception RVA wrap and SizeOfImage crossing, bounded Security certificate framing, and Security file-offset out-of-file/overflow cases.

Malformed candidates are passed only to the verifier and are never executed. The test writes a machine-readable JSON report under `Build/CA491VerifierRepair`.

## Qualification gate

The candidate is not accepted until the exact branch head passes its Windows workflow, the artifact/report is inspected, and all inherited regression/evidence gates are confirmed. A green run is required; this document does not claim a run has passed.

No merge, default-branch change, frozen-baseline promotion, or release authorization is implied.
