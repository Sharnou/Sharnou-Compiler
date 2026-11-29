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

## Source-layout hypothesis - not an acceptance assumption

A source-level reading suggested a possible descriptor/IAT layout conflict in the archived compiler. That prediction is recorded only to guide later comparison. It is **not an observed PE fact**, is not encoded as a parser expectation, and does not define any required descriptor index, field value, or overlap length.

The independent parser reads the retained image's own PE headers, section mappings, import and IAT data-directory ranges, descriptor bytes and thunk tables. It reports every observed descriptor slot until it encounters an entry whose five DWORD fields are all zero, or until a declared bound or mapping error stops the scan. The measured overlap is computed from the two directory ranges present in the PE. No fixed overlap or descriptor-slot value is accepted in advance.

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

## Forensic source payload integrity finding - 2026-11-30

The first E.3.1 attempt (#46321679625) stopped in the original PowerShell gzip preflight. That initially appeared to be a CRC-only transport problem. A separate Windows raw-DEFLATE recovery attempt (#46325027108, artifact #15335575898) then established that the **compressed payload body itself expands to bytes that do not match the reviewed source pin**:

- Original packed payload: 9,065 bytes; SHA-256 `20f9ad641d80f600804fe1080d2ef02404a6aa29f3b758c38028fcf13a4b28f5`.
- Stored gzip trailer: CRC32 `ac0650d8`, ISIZE 31,239.
- Raw-DEFLATE expansion: 31,240 bytes; computed CRC32 `df9bf2bf`; observed source SHA-256 `f11570b71fefeece29e01ced2a7ade2924117030d475022a19fd14b3adf6fb5b`.
- Expected reviewed source pin: `8b350335a2d2dc18b6cf3b803d13b0300e18e59e89b06db1393f405999ac65e3`.

A canonical gzip round-trip reproduced the untrusted 31,240-byte candidate exactly, which isolates the defect to the checked-in source payload rather than the new round-trip code. The candidate did not match the reviewed source digest and its trailing source bytes were visibly corrupted. It was therefore **not executed**. The gzip payload, recovery helper, launcher and dedicated recovery workflow have been removed from this candidate branch so they cannot be mistaken for qualified source.

## Replacement plain-source implementation - 2026-11-30

The candidate now contains `Tools/BaselineProvenance/Invoke-H4M1M6ImportForensics.ps1` as readable plain PowerShell source. It verifies same-run E.2 identity, extracts only the three pinned archive members needed for this diagnostic reproduction, verifies the original compiler/verifier/Hello hashes, applies an exact-one-match cleanup-catch patch to a diagnostic-only compiler copy, and runs that copy with the original archived verifier. The archived compiler and verifier source files and original archive are not modified.

The rejected output is copied to `Rejected-Hello.exe` and SHA-256 checked **before** the PE parser opens it. The independent bounded parser records the DOS/PE/COFF/PE32+ headers, section mappings, data directories, calculated import/IAT intersection, every observed 20-byte descriptor's raw bytes and five fields, bounded DLL-name reads, and bounded lookup/IAT thunk observations. Mapping and truncation problems are recorded as parser observations where possible. The parser does not require a fixed descriptor index, zero-field pattern, or overlap size. The report explicitly leaves `root_cause_status=UNIDENTIFIED_PENDING_INDEPENDENT_REVIEW`.

The updated Windows preflight parses the plain source in Windows PowerShell 5.1 and rejects references to the damaged gzip transport, source-layout-specific assertions, compiler/verifier substitutions, and any premature root-cause acceptance. The exact-head Windows capture and artifact inspection are still pending. No PE has yet been retained by this replacement implementation; no descriptor defect is established; no compiler source has been changed. E.3.2 remains blocked until the actual `Rejected-Hello.exe` bytes and corresponding parser report are inspected.
