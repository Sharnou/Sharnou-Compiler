# CA-3.1 — Windows x64 unsigned 64-bit immediate boundary audit

**Date:** 2026-11-30  
**Workstream:** CA-3, AMD64 code generation and Windows x64 ABI  
**Parent:** CA-1.2 Stage0 IAT layout candidate, PR #80  
**Audit branch:** `devagent-ca3-u64-immediate-audit-20261130`  
**Scope:** read-only pre-fix observation. No compiler, ABI module, PE verifier, or frozen baseline source repair is included.

## Why this boundary is audited

`Tools/SharnouWin64Abi.psm1` classifies `U64` and `UINT64` as supported 64-bit unsigned integer ABI classes. The same module validates descriptor-kind `Immediate` values before `Stage0/SharnouCompiler.ps1` emits the native-call immediate.

The reviewed implementation converted each immediate to signed `Int64` in both validation and serialization. Windows PowerShell 5.1 confirmed this rejects valid unsigned bit patterns at and above `0x8000000000000000`, despite the ABI descriptor advertising full U64 support. The audit itself remains read-only and did not change production source.

## Reproduction matrix

The Windows runner executes the actual ABI helper for these values:

| Type | Value | Expected by declared type | Purpose |
|---|---:|---|---|
| U64 | 0 | Accept | Lower bound control |
| U64 | 9,223,372,036,854,775,807 | Accept | Largest signed-positive control |
| U64 | 9,223,372,036,854,775,808 | Accept | First unsigned value above Int64.MaxValue |
| U64 | 18,446,744,073,709,551,615 | Accept | UInt64.MaxValue |
| I64 | -9,223,372,036,854,775,808 | Accept | Signed lower-bound control |
| I64 | 9,223,372,036,854,775,807 | Accept | Signed upper-bound control |

Each case records:
- whether `Assert-SharnouWin64ArgumentDescriptor` accepts the immediate;
- exact PowerShell exception text on rejection;
- whether the compiler's current `[Int64]` emitter cast can serialize the value;
- exact emitted little-endian bytes where serialization succeeds.

The observation also records SHA-256 for the exact Stage0 compiler and ABI module under test. The test deliberately exits successfully only when the intended pre-fix defect pattern is reproduced; it does not modify either source.

## Acceptance for the audit observation

A finding is confirmed only if the run shows all of the following on Windows PowerShell 5.1:
1. The type descriptor advertises U64 as supported, unsigned, and 64 bits wide.
2. U64 zero and Int64.MaxValue controls are accepted.
3. U64 values with bit 63 set are rejected or cannot pass through the emitter's signed Int64 cast.
4. Signed I64 minimum and maximum controls still pass.
5. The report captures the exact source hashes and failure signatures.

All five conditions were met by the exact-head Windows observation on run [46396428193](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46396428193). The recorded result is 2/2 valid high-bit U64 values rejected and 4/4 signed/low-range controls accepted.

## Separation from repair and frozen baseline

The defect was confirmed. The repair is isolated in CA-3.2 draft PR [#87](https://github.com/Sharnou/Sharnou-Compiler/pull/87). Its requirements are:
- preserve signed I64 range checks;
- represent U64 immediates as UInt64 bit patterns without signed narrowing;
- validate the complete unsigned range before emission;
- serialize the exact eight-byte little-endian bit pattern;
- add high-bit, all-ones, boundary, negative-rejection and malformed-type tests;
- rerun the existing Win64 ABI matrix and native-call compilation tests;
- rerun and preserve the separate E.3.2 frozen 83/83 Windows reference.

No fix belongs in this audit PR.

## Frozen M1-M6 reference

The E.3.2 reference remains a separate immutable gate:
- expected: 83 executed, 83 passed, 0 failed, 0 skipped;
- archive, sidecar, verifier and five original suite drivers remain hash-pinned;
- additive CA audit cases are not inserted into, subtracted from, or used to rewrite the 83-case reference;
- the historical original compiler replay remains a separate 79/83 failure record.

## Current disposition

- Static candidate identified: signed Int64 conversion on an advertised U64 path.
- Windows PowerShell 5.1 reproduction: COMPLETE; run [46396428193](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46396428193) passed the six-case audit and final workflow gate.
- Audit artifact [15366451913](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46396428193/artifacts/15366451913): ZIP 1,506 bytes, SHA-256 `479b7a870ce3ae8f342fa678c12d151f0d4814c6f0a11721b10ef243bb868808`; observation JSON SHA-256 `7522a684753b8cfd21b9a767d77f982d38e7e4718fded36c709208d32ab436b5`.
- Exact-head Windows workflow also reran E.3.2 frozen M1-M6 reference: 83 executed, 83 passed, 0 failed, 0 skipped; Fix1 artifact [15368780783](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46396428193/artifacts/15368780783) inspected independently. Original unmodified replay remains 79 executed, 36 passed, 43 failed, 0 skipped.
- Compiler/ABI source repair: implemented separately on isolated CA-3.2 PR #87; exact-head Windows qualification pending.
- E.3.2 reference: FROZEN; no baseline promotion.
- Default branch/release: unchanged.
