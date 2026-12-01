# CA-4.9.3 - Attribute Certificate Table Tail and Padding Validation

Status: **implementation committed; exact-head Windows qualification pending.**

## Qualified parent

- CA-4.9.2 exact tested parent: `12cd5d4e4390164dc31414cf2873be4de56dd639`.
- Parent push run [46542592881](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46542592881): success.
- Parent PR run [46542597134](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46542597134): success.
- Parent mutation evidence: CA-4.9.1 83/83 and CA-4.9.2 17/17.

## Pre-fix forensic evidence and standards review

Initial audit commit: `754e6273abcf1b678121a21049f4868c66af2edc`; Windows push run [46593612443](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46593612443).

- Artifact ID: `15460368778`; archive size: 13,339 bytes.
- Archive SHA-256: `2698fc7777cbc84014122a661cacb0435356cf169be78abd66d4598673187ff8`.
- Initial report: `ca4-9-3-certificate-table-tail-audit.v1.json`; SHA-256 `02c33320393b1b4bec8bd6f4afac53351aaa5ff53d219ca9b533738e065b7ef1`.
- Runner: Windows / Windows PowerShell 5.1.26100.33822.
- Fresh baseline: 7,680 bytes; SHA-256 `da9753e84ed5991fec42e8e96b223e0b53b68eb097c5aace3bad263d72f995f6`.
- Maximum section raw end: 7,680, equal to baseline EOF.

The initial hypothesis labeled four mutations invalid. A source review of the Microsoft PE specification refined that interpretation before changing the verifier:

1. **Confirmed gap:** trailing bytes after the certificate table are accepted, even though the Stage0 profile rejects a nonzero Debug directory and has no supported data following the table. The certificate table must therefore terminate the file.
2. **Confirmed gap:** nonzero bytes between a record's declared `dwLength` and the next 8-byte-aligned record position are accepted. The specification describes zero padding for certificate record alignment.
3. The two mutations that inserted eight bytes *before* an otherwise aligned certificate table are not universal PE-format violations. They are pre-existing file content before the certificate table; they are not evidence that the certificate table itself is misplaced. They are reclassified as valid prior-overlay controls, not verifier defects. CA-4.9.3 must not ban bytes preceding the terminal certificate table or overlap CA-4.10's broader overlay audit.

This review follows Microsoft's [PE Format - Attribute Certificate Table](https://learn.microsoft.com/en-us/windows/win32/debug/pe-format#the-attribute-certificate-table-image-only): certificate/debug data occupy the end of an image with the certificate table immediately before Debug data where present; certificate entries use quadword alignment; the directory's address is a file offset; record traversal rounds `dwLength` to 8 bytes; and alignment padding is zero. See also the PE Format discussion of certificate/debug placement and the `WIN_CERTIFICATE` padding rules.

## Narrow repair implemented

`Tools/SharnouPEVerify.ps1` now adds only two checks within its existing Security-directory validation:

- After the existing file-offset, bounded-record, and section-overlap checks, require `Security.Address + Security.Size == File.Length`. This is scoped to the current Stage0 profile, which rejects a nonzero Debug directory. Pre-existing bytes before the certificate table remain permitted.
- When advancing a certificate record by rounded `dwLength`, require every byte between the declared length and the next 8-byte boundary to be zero.

Existing safeguards remain unchanged: 8-byte certificate-table offset alignment, file bounds, WIN_CERTIFICATE header minimum/revision/type validation, unique revision/type checks, padded-length bounds and exact table-size accounting. This is structural validation only; it does not calculate Authenticode digests, parse PKCS#7, validate trust chains, or verify signatures.

## Final Windows regression matrix

`Tests/PEVerifier/Test-CertificateTableTailBounds.ps1` compiles a fresh Stage0 PE and checks seven cases:

1. Clean unsigned Stage0 baseline - accepted.
2. Single certificate table at EOF - accepted.
3. Multiple unique certificate entries at EOF - accepted.
4. Certificate table after pre-existing opaque overlay bytes - accepted.
5. A record with zero alignment padding - accepted.
6. Certificate table followed by trailing overlay bytes - rejected with the terminal-file diagnostic.
7. Nonzero bytes between `dwLength` and the rounded record boundary - rejected with the zero-padding diagnostic.

Each case records its PE hash, expected/actual outcome, diagnostic, changed offsets, and byte length. The report binds repository, exact commit, Windows run/attempt, runner, PowerShell version, source hashes before/after, baseline geometry/hash, and frozen-reference non-modification flags. The pre-fix audit and final regression remain separate report schemas.

## Qualification gate

Do not mark CA-4.9.3 complete until the exact branch head passes both push and PR Windows workflows and the CA-4.9.3 artifact is downloaded and independently verified. The same runs must retain CA-4.9.1 (83/83), CA-4.9.2 (17/17), applicable CA gates, H.4.0-B/C/D, and the historical evidence gates:

- E.3.2 isolated Fix1: exactly 83 executed / 83 passed / 0 failed / 0 skipped.
- Original M1-M6 replay: separately preserve 79 executed / 36 passed / 43 failed / 0 skipped, with the original import-table gate still failed and preserved.

The Fix1 result must not replace or relabel the original historical replay. The model-readiness gate remains blocked by its independent artifact qualification requirements.

CA-4.9.3 is stacked on CA-4.9.2 in PR #113. Keep the PR draft/open/unmerged; no default-branch change, baseline promotion, merge, or release is implied. Keep CA-4.10's broader section-table, image/file extent, and overlay audit separate.
