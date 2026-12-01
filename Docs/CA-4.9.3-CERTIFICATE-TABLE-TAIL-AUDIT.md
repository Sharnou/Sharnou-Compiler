# CA-4.9.3 - Attribute Certificate Table Tail-Layout Audit

Status: **Windows pre-fix audit pending.** Parent is the exact-head-qualified CA-4.9.2 candidate.

## Parent and isolation

- Parent commit: `12cd5d4e4390164dc31414cf2873be4de56dd639`.
- Parent Windows push run: [46542592881](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46542592881) - success.
- Parent matching PR run: [46542597134](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46542597134) - success.
- Parent CA-4.9.2 matrix: 17/17; CA-4.9.1 inherited matrix: 83/83.
- This initial increment is audit-only. It does not change `Tools/SharnouPEVerify.ps1`, Stage0 compiler output, or frozen historical evidence.

## Finding under test

The current verifier validates the Security directory as a file-offset range, parses bounded WIN_CERTIFICATE records, checks 8-byte alignment, and rejects overlap with PE headers or section raw data. The current implementation does not appear to require the certificate table to occupy the final bytes of the image, does not bind its start to the end of Stage0 section raw data, and does not inspect bytes skipped when it rounds each record's `dwLength` up to an 8-byte boundary.

The Microsoft PE format describes attribute certificate entries as quadword-aligned, requires zero padding between the original image end and the certificate table to achieve alignment, advances across entries by `dwLength` rounded to an 8-byte multiple, and places attribute certificates at the very end of an image file (immediately before Debug data when present). Stage0 rejects nonzero Debug directory entries, so this profile's certificate table has no following Debug section and must terminate at EOF. See [Microsoft PE Format - Attribute Certificate Table](https://learn.microsoft.com/en-us/windows/win32/debug/pe-format#the-attribute-certificate-table-image-only), especially the file-placement and record-framing sections.

The end-of-file and immediate-after-section rules are deliberately Stage0-profile constraints. They are not asserted as universal PE rules for files that legitimately contain a supported Debug directory or other format-specific content.

## Windows mutation matrix

`Tests/PEVerifier/Test-CertificateTableTailBounds.ps1` compiles a fresh Stage0 PE and records the exact section raw-data end. It tests:

1. Unsigned clean Stage0 baseline - positive.
2. One valid bounded certificate at canonical section-end/EOF - positive.
3. Multiple unique certificate records at canonical section-end/EOF - positive.
4. Certificate table followed by trailing overlay bytes - expected rejection.
5. Certificate table detached from section raw data by a nonzero unowned gap - expected rejection.
6. Certificate table detached by an unnecessary zero gap - expected rejection under the strict Stage0 profile.
7. Nonzero bytes in the inter-record alignment padding implied by rounded `dwLength` - expected rejection.

The initial audit records actual acceptance/rejection without changing compiler/verifier sources. It binds exact commit, run, runner, PowerShell version, source hashes before/after, baseline hash/geometry, case hashes, changed offsets, and whether each invalid candidate was accepted. The two frozen E.3.2 and original M1-M6 references are asserted unmodified.

## Acceptance sequence

1. Complete the pre-fix Windows audit and inspect its report/archive. Do not count a test harness success as a verifier repair.
2. If the Windows evidence confirms accepted malformed Stage0-profile candidates, make only the demonstrated verifier changes, preserving detailed existing Security diagnostics and valid certificate-table positive controls.
3. Convert the audit into a fail-closed regression matrix and rerun CA-4.9.1 (83/83), CA-4.9.2 (17/17), inherited CA/H.4.0 gates, E.3.2 (83/83/0/0), and the separately preserved original replay (79/36/43/0).
4. Independently inspect exact-head Windows artifacts and report hashes. No merge, default-branch update, baseline promotion, or release is implied.

## Scope exclusions

- No Authenticode digest calculation, PKCS#7 parsing, trust-chain validation, timestamp validation, or signature trust decision.
- No broad ban on PE overlays or optional PE directories outside the explicit Stage0 certificate profile.
- No changes to CA-4.10's broader section-table, image/file extent, header-slack, and overlay audit.
- No mutation or execution of malformed PE inputs; the candidates are passed only to the verifier.
