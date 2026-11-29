# H.4.0-E.3.1 - Original M1-M6 import-descriptor forensic capture

Date: 2026-11-30  
Repository: Sharnou/Sharnou-Compiler  
Candidate: PR #72, draft, open and unmerged.

## Problem statement

The exact-head Windows run 46313284224 completed inherited suites, E.1 and E.2, then failed the original M1-M6 replay while building Examples/Hello.sharnou. The archived verifier rejected the generated PE with:

`Import descriptor has a missing name or IAT.`

The archived compiler deletes the output file in its verifier-failure catch block. Therefore the earlier E.3 artifact recorded the failure but did not retain PE bytes for identifying the malformed import descriptor.

Observed replay accounting: 83 expected, 79 executed, 36 passed, 43 failed, 0 skipped. The four PE-verifier tests were blocked by the missing Hello.exe prerequisite. The original compiler, verifier and test harness inputs matched their pinned SHA-256 values; the original source archive remained unchanged.

## E.3.1 scope and method

E.3.1 is forensic capture only. It does not repair the archived compiler, alter the original archive, substitute a different toolchain, or authorize a baseline.

The runner verifies same-run E.2 branch/commit/workflow binding and the exact original M1-M6 archive identity. It extracts only the original compiler, PE verifier and Hello source into an isolated workspace and checks their archive-derived SHA-256 pins. It patches exactly one cleanup catch in a diagnostic-only compiler copy to retain a rejected output file. The original archived PE verifier remains byte-identical and continues to perform the rejection.

A bounded independent PE32+ parser records DOS/PE/COFF/optional headers, section mappings, RVA-to-file mappings, import and IAT data directories, all complete import descriptor fields and raw bytes, bounded DLL strings, lookup/IAT thunk sequences and directory overlap. The diagnostic report binds the rejected PE hash and source hashes to the workflow run and proves the original archive hash is unchanged.

The diagnostic implementation is gzip-compressed to keep the repository transport compact. The checked-in PowerShell launcher expands it beside itself, executes it with the original parameters, and removes the temporary expanded file. The Windows preflight decompresses the same payload and parses its syntax before execution.

## Source-layout hypothesis to verify

The archived compiler declares eight import descriptors at .idata offsets 0x00 through 0x8C; the ninth 20-byte descriptor at 0xA0 is the intended null terminator. The compiler also assigns the third IAT an offset of 0xA0. Its 64-bit thunk entries therefore appear to overwrite the terminator descriptor. The import directory is declared as 0xB4 bytes and the IAT directory starts at .idata+0x70, suggesting 0x44 bytes of directory overlap.

This source-derived layout predicts a corrupted descriptor at index 8, including a zero Name RVA with a nonzero FirstThunk. It remains a hypothesis until the retained PE independently confirms the exact raw fields, offsets and data-directory values.

## Evidence artifact

The Windows run must upload a separate E.3.1 artifact containing:

- Rejected-Hello.exe and its size/SHA-256.
- pe-import-forensics.v1.json with parsed headers/sections, all descriptors, raw descriptor hex, DLL strings and errors, lookup/IAT thunk observations and import/IAT directory overlap.
- e3-1-forensic-manifest.v1.json binding the evidence to the exact commit and same-run E.2 manifest, archive/compiler/verifier/Hello hashes, diagnostic patch count, reproduction result and archive immutability.
- The diagnostic-only compiler copy and captured stdout/stderr.
- A failure report if any precondition, reproduction or parser assertion fails.

## Acceptance criteria

E.3.1 passes only when the original archive and source pins are verified, the cleanup catch matches exactly once, the untouched original verifier reproduces the original error, the rejected PE is retained, and an independent bounds-checked PE32+ parser proves descriptor corruption from exact bytes and data-directory ranges. The archive hash must remain unchanged. The evidence artifact must be inspected before E.3.2 begins.

## Downstream boundary

E.3.1 does not make the original 83-case replay pass. E.3.2 is a separate compiler repair designed only after byte-level evidence confirms the defect. E.3 must then be rerun without adapters or altered historical fixtures. E.4 remains not started; H.4.0-F remains closed.


## E.3.1 Windows execution failure record - run 46321679625

The second exact-head attempt did not qualify the forensic runner. The PowerShell preflight detected a gzip CRC mismatch while decompressing the committed implementation payload. This is a transport/payload-integrity failure, not evidence about the archived PE or its import table. The fail-closed preflight stopped before archive extraction, compiler execution, or modification of any archived input. E.3.1 therefore has **FAILED_PAYLOAD_INTEGRITY** status; no rejected PE was retained and no root cause was established. The payload must be reissued byte-for-byte against the pinned expanded-source SHA-256 before another Windows attempt.

## Source-payload recovery implementation - 2026-11-30

A Windows recovery helper, `Tools/BaselineProvenance/Recover-H4M1M6ForensicsSource.ps1`, now reads the raw DEFLATE member independently of the gzip footer. It accepts the expanded source only when its SHA-256 equals the reviewed pin `8b350335a2d2dc18b6cf3b803d13b0300e18e59e89b06db1393f405999ac65e3`, verifies the original CRC32/ISIZE trailer separately, and emits a canonical GZipStream round-trip plus a recovery manifest. It does not extract the historical archive or execute either archived toolchain component.

The exact-head Windows result is pending. The helper must prove the expanded source hash in Windows PowerShell 5.1 before the source is reviewed. The parser must not treat the 68-byte overlap or the hypothesized descriptor slot/field values as acceptance assumptions; it must report the actual retained PE fields and offsets. E.3.2 remains blocked until the `Rejected-Hello.exe` artifact has been inspected.
