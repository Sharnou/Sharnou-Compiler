# H.4.0-E Independent Archive Comparison

**Classification: DIFFERENT**  
**Evidence class:** Independent raw-byte review using materialized ZIP bytes. This is supplementary evidence, not a Windows PowerShell 5.1 qualification result.

## Verified archive identities

| Property | M1-M6 original | R25-R4 |
|---|---:|---:|
| Raw bytes | 95,939 | 1,526,590 |
| SHA-256 | `0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164` | `CA01AEACB2E35C6E8039E58F15202A01399DAEA3E0A24E7B4D357772C8EF1274` |
| File entries | 126 | 611 |
| ZIP CRC / decompression | PASS | PASS |

M1-M6's original SHA256 sidecar is embedded at `Sharnou-Compiler-Milestone6/SHA256SUMS.txt`: 12,820 bytes; SHA-256 `61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9`. It lists 125 files. All 125 member hashes match exactly; zero malformed, duplicate, missing, unlisted, or mismatched entries.

## Path/content comparison

M1-M6 archive paths were normalized by removing only the common `Sharnou-Compiler-Milestone6/` root prefix.

| Result | Count |
|---|---:|
| Common relative paths | 126 |
| Byte-identical common files | 111 |
| Changed common files | 15 |
| M1-M6-only paths | 0 |
| R25-R4-only paths | 485 |

The changed common paths are:

```text
ARCHITECTURE.md
Build.ps1
Dev.ps1
README.md
Run.ps1
SHA256SUMS.txt
TEST_PLAN.md
Test.ps1
Tests/Negative/UnsupportedSyntax.sharnou
Tests/Test-EngineFoundations.ps1
Tests/Test-Stage2.ps1
Tests/Test-Stage4.ps1
Tests/Test-Stage5.ps1
Tests/Test-Stage6.ps1
Tools/SharnouPEVerify.ps1
```

The M1-M6 negative unsupported-syntax fixture uses an `if` statement; R25-R4 changes it to `elif` because Stage 7A made `if` supported. Multiple runners also change the compiler path, and the PE verifier source differs. These are substantive test/fixture/tool differences, so the baselines cannot be treated as identical or equivalent.

## Preserved historical M6 failure

The original M6 compiler's import-table gate remains FAILED. The separate ImportTable Fix1 and M6 Compatibility Restoration are corrective artifacts with separate hashes. A retained supplement reports a corrected compatibility 83/83 replay, but it does not provide a complete compiler SHA-to-result binding or the historical runner SHA/invocation. This result is retained as reported evidence, not owner authorization of a replacement compiler baseline.

## Remaining acceptance

The PowerShell 5.1 auditor's exact-head Windows qualification, its execution on the actual two ZIP archives, and a separate exact-head replay of the preserved M1-M6 83-case suite remain pending. The original archives have not been merged or substituted. H.4.0-F is not started.
