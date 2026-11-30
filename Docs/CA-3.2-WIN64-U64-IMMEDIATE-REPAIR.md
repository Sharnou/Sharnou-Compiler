# CA-3.2 — Repair Win64 unsigned 64-bit immediate validation and emission

**Date:** 2026-11-30  
**Parent audit:** CA-3.1, PR #86  
**Repair branch:** `devagent-ca3-u64-immediate-fix-20261130`  
**Disposition:** IMPLEMENTED IN ISOLATED CANDIDATE; EXACT-HEAD WINDOWS QUALIFICATION PENDING.

## 1. Confirmed pre-fix failure

CA-3.1 Windows run [46396428193](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46396428193), commit `dc9fe3700c6f00e29f916e4ca8715c2ac7418779`, reproduced a native ABI contract violation under Windows PowerShell 5.1.26100.33822:

- U64 is advertised as supported, unsigned and 64 bits.
- U64 zero and Int64.MaxValue pass.
- U64 `0x8000000000000000` and `0xFFFFFFFFFFFFFFFF` fail because validation casts through System.Int64.
- Stage0's immediate emitter independently casts every descriptor value to Int64 and fails with the same overflow for both high-bit patterns.
- I64 minimum and maximum controls pass.

Pre-fix observation artifact [15366451913](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46396428193/artifacts/15366451913), ZIP SHA-256 `479b7a870ce3ae8f342fa678c12d151f0d4814c6f0a11721b10ef243bb868808`; observation JSON SHA-256 `7522a684753b8cfd21b9a767d77f982d38e7e4718fded36c709208d32ab436b5`.

The failure is in the compiler-owned ABI descriptor validation/emission path. It is not a claim that Sharnou's source language currently exposes a general U64 literal type.

## 2. Repair

`Tools/SharnouWin64Abi.psm1` now has one canonical immediate-value conversion path:
- It accepts only integral CLR value types, preventing decimal/floating-point truncation.
- Signed descriptors parse/range-check as Int64; narrower signed widths retain exact I8/I16/I32 bounds.
- Unsigned descriptors parse/range-check as UInt64; U8/U16/U32 retain their exact upper bounds; U64 accepts the complete UInt64 domain, including bit 63 and UInt64.MaxValue.
- Negative inputs to unsigned descriptors and values outside the declared width fail closed.
- `Convert-SharnouWin64ImmediateToBytes` emits the validated value as Int64 for signed types or UInt64 for unsigned types, preserving the exact eight-byte little-endian machine bit pattern.

`Stage0/SharnouCompiler.ps1` no longer serializes every native Immediate by casting directly to Int64. It routes emission through the new signedness-aware ABI encoder after the existing descriptor validation.

The helper is used by the compiler itself and directly regression-tested; Stage0 integration is also pinned by the native import marshalling test. No external compiler, assembler, linker, or runtime is introduced.

## 3. Regression coverage

`Tests/Test-Win64AbiPlanner.ps1` adds:
- U64 zero, Int64.MaxValue, high-bit-only and UInt64.MaxValue acceptance;
- exact eight-byte little-endian output for each U64 boundary;
- I64 minimum and maximum preservation and exact two's-complement output;
- negative U64/U32 rejection and rejection of a UInt64 value above signed I64 maximum;
- U8 maximum and overflow, I8 minimum and overflow, and U32 zero-extension boundary encoding;
- rejection of non-integral CLR values.

`Tests/Test-NativeImportMarshalling.ps1` now requires Stage0 to call the shared signedness-aware encoder and rejects reintroduction of the unconditional Int64 emitter cast.

## 4. Frozen reference and workflow

The inherited Windows workflow retains the CA-3.1 pre-fix evidence as an already completed parent-PR finding; the pre-fix reproduction step is skipped on this repair branch so it does not incorrectly expect a repaired source tree to fail. The workflow still runs:
- the existing Win64 ABI planner;
- native imported-call marshalling and generated PE verification;
- inherited H.4 ABI and unwind tests;
- the unchanged E.3.2 candidate 83-case M1-M6 reference and final evidence gate.

The 83 reference test drivers, archive, sidecar, archived verifier and E.3.2 candidate evidence are not modified. No CA-specific tests are inserted into the 83-case total. The historical original compiler 79/83 failure remains separate and preserved.

Acceptance requires exact-head Windows success, U64 high-bit/max values accepted and encoded exactly, negative/overflow cases rejected, signed I64 behavior unchanged, native import marshalling passes, and unchanged E.3.2 reference exactly 83 executed / 83 passed / 0 failed / 0 skipped with inspected artifacts and hashes.

## 5. Current status

- CA-3.1 pre-fix U64 defect reproduction: COMPLETE.
- CA-3.2 source and focused regression implementation: IMPLEMENTED IN ISOLATED BRANCH.
- Exact-head Windows qualification: PENDING.
- Frozen E.3.2 83/83 result: PRESERVED; must be revalidated on the exact repair head before CA-3.2 qualification.
- Default branch, baseline and release: UNCHANGED / NOT AUTHORIZED.
