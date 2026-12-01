# CA-4.9.2 - Stage0 RVA Mapping and Virtual-Section Boundaries

Status: implementation candidate; Windows qualification pending.

## Parent qualification gate

CA-4.9.1 is evidence-qualified on exact commit `2b0612277b6241e8d025a0205182a9cf216daaa7` by Windows run `46473923079`. The mandatory CA-4.9.1 report artifact was downloaded and inspected: 83 cases, 83 passed, 0 failed; every case PE member hash matched its report record. The dedicated artifact digest is `sha256:7d95c80182c235628a45fbc89677f3f438144476385af7108dd0af1495dddbc1`. The E.3.2 Fix1 historical reference remains 83/83/0/0; original M1-M6 remains 79/36/43/0 and is preserved separately.

This milestone is stacked on that qualified CA-4.9.1 head. It does not modify or promote the CA-4.9.1 evidence.

## Finding

The current Stage0 verifier's `Convert-RvaToOffset` maps a request by checking it against the section's `RawSize`, but it does not also require the requested RVA extent to fit inside the section's declared `VirtualSize`. The GlobalPointer check verifies that the RVA is below `SizeOfImage` and then calls this mapper. `Read-AsciiZAtRva` also scans up to the section's raw-file end.

The CA-4.9.1 baseline contains alignment padding that exercises the distinction:

| Section | RVA | VirtualSize | SizeOfRawData |
| --- | ---: | ---: | ---: |
| .text | 0x1000 | 0x404 | 0x600 |
| .rdata | 0x2000 | 0x3B | 0x200 |
| .idata | 0x3000 | 0xC00 | 0xC00 |
| .reloc | 0x4000 | 0xC | 0x200 |
| .pdata | 0x5000 | 0xC | 0x200 |
| .xdata | 0x6000 | 0xC | 0x200 |

The existing GlobalPointer code path therefore has a concrete probe at the first raw-padding byte of one of these sections: it is still below `SizeOfImage` and has a raw file offset, even though it is outside the declared Stage0 virtual content. The import-name parser has a related scan-boundary probe: a NUL terminator can be placed after `VirtualSize` but before the end of `SizeOfRawData`.

This is a Stage0 profile hardening objective. It is not a claim that every PE/COFF file with `SizeOfRawData > VirtualSize` is structurally invalid. The Microsoft PE format describes `VirtualSize` as the section's loaded size and notes that `SizeOfRawData` is rounded to `FileAlignment`, so the raw size can be larger. Data-directory RVA semantics and the Certificate Table's file-offset exception must remain distinct.

## Implementation contract

1. For an RVA-backed read of nonzero length, compute the request end in widened arithmetic and require the complete half-open range to fit inside both:
   - the section's declared virtual extent, and
   - the section's raw-backed extent.
2. Compute the corresponding file offset only after both range checks. Retain the final file-size bounds check.
3. Treat a zero-fill-only part of a section (`VirtualSize > SizeOfRawData`) as virtual memory without file backing; PE verifier reads must not fabricate file bytes for it.
4. Bound `Read-AsciiZAtRva` to the intersection of the section's virtual and raw-backed extents. A terminator in alignment padding is not a complete Stage0 string.
5. Route GlobalPointer's one-byte target and every existing Stage0 RVA/table/string access through the same checked mapper.
6. Leave Security Directory validation on its separate file-offset path. Do not pass its address through RVA conversion.
7. Preserve the existing Stage0 six-section PE32+ contract, exact directory policy, import/IAT/unwind/relocation validators, and no-blanket-overlap rule.

## Mutation matrix

`Tests/PEVerifier/Test-OptionalHeaderVirtualSectionBounds.ps1` compiles a fresh Stage0 image and records:

- clean image acceptance;
- positive GlobalPointer targets on the final declared virtual byte for .text, .rdata, .reloc, .pdata, and .xdata;
- rejection of the first raw-padding byte for each of those sections, an interior .text raw-padding target, and an inter-section alignment-gap RVA;
- a positive import DLL name wholly contained within .rdata VirtualSize;
- rejection when a DLL name begins in raw padding;
- rejection when a DLL name begins within VirtualSize but its NUL terminator exists only in raw padding.

Malformed PE candidates are passed only to the verifier and are never executed. Every test records its expected/actual outcome, diagnostic, and PE SHA-256. The report also records the exact source commit, workflow run, verifier/test-driver hashes, runner OS, PowerShell version, baseline digest, and historical-reference preservation flags.

## Required qualification

- Exact-head Windows PowerShell 5.1 workflow success.
- CA-4.9.1 83-case matrix re-run and artifact uploaded.
- CA-4.9.2 matrix all-pass result, including positive controls and exact diagnostic assertions.
- CA-4.9.2 artifact exists at `Build/CA492VirtualSectionBounds`; workflow uses `if-no-files-found: error`.
- Download both reports and independently verify each case PE hash against the archive member and verify the artifact ZIP digest.
- Confirm E.3.2 Fix1 remains 83 executed / 83 passed / 0 failed / 0 skipped; preserve original M1-M6 as 79 / 36 / 43 / 0.
- Confirm all inherited H.4.0 ABI/unwind and frontend gates pass.

## References

- Microsoft PE Format, Optional Header and section-header fields: https://learn.microsoft.com/en-us/windows/win32/debug/pe-format
- Microsoft PE Format, section table semantics for `VirtualSize` and `SizeOfRawData`: https://learn.microsoft.com/en-us/windows/win32/debug/pe-format#section-table-section-headers
- Microsoft IMAGE_DATA_DIRECTORY structure: https://learn.microsoft.com/en-us/windows/desktop/api/winnt/ns-winnt-image_data_directory

No merge, default-branch promotion, frozen-baseline replacement, or release authorization is implied.
