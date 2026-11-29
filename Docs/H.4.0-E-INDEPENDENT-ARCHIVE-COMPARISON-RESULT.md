# H.4.0-E Independent Archive Comparison Result

**Classification: DIFFERENT**  
**Method:** independent Python review of materialized raw ZIPs, sidecar entries, CRC and member SHA-256. This is supplementary evidence, not Windows PowerShell 5.1 qualification.

| Metric | M1-M6 | R25-R4 |
|---|---:|---:|
| Archive bytes | 95,939 | 1,526,590 |
| Archive SHA-256 | `0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164` | `CA01AEACB2E35C6E8039E58F15202A01399DAEA3E0A24E7B4D357772C8EF1274` |
| File entries | 126 | 611 |
| ZIP CRC/decompression | PASS | PASS |

M1-M6 original embedded SHA256SUMS:
- Path: `Sharnou-Compiler-Milestone6/SHA256SUMS.txt`
- SHA-256: `61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9`
- 125 entries, 125 matching members, zero malformed, duplicate, missing, unlisted, or mismatched records.

## Path/content comparison

The M1-M6 root prefix `Sharnou-Compiler-Milestone6/` was removed for relative-path comparison. All other path spelling and file contents were retained.

| Result | Count |
|---|---:|
| Common paths | 126 |
| Identical common files | 111 |
| Changed common files | 15 |
| M1-M6-only files | 0 |
| R25-R4-only files | 485 |

Changed files include test scripts, test fixtures, test runners/compiler paths and PE verifier source. The original negative unsupported-syntax fixture uses `if` in M1-M6 but was changed to `elif` in R25-R4 because Stage 7A added `if` support. Therefore, same 83-case totals do not establish equivalent baselines.

Machine-readable detail: `Tests/BaselineProvenance/independent-archive-comparison.v1.json`.

## Acceptance boundary

The raw ZIPs and M1-M6 sidecar are independently hash-verified. The original M6 compiler's historical import-table gate remains FAILED. A separate corrected Fix1 replay is reported as 83/83, but the retained provenance supplement does not bind every result to the exact compiler hash and does not include the original runner SHA/invocation. It is not treated as a selected, owner-approved baseline.

Windows PowerShell 5.1 auditor qualification against the real archives and an exact-head M1-M6 83-case replay remain pending. H.4.0-F remains not started.
