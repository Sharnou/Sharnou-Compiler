# NC.3B.4C.2A — Native personality leaf as a validated EHANDLER HandlerRVA

**Milestone:** NC.3B.4C.2A  
**Tracking:** [Issue #181](https://github.com/Sharnou/Sharnou-Compiler/issues/181)  
**Parent:** C1 exact qualified source head `3e7d0217ab40f48404d91a00fcd04c31c10c0e01), PR #172.  
**Current status:** Implementation candidate present on `nc/nc-3b-4c-2a-personality-leaf-handler`; exact-head Windows qualification is pending. This document does not claim a pass.

## Problem

C1 intentionally emits `SharnouSehPersonality` as a fixed six-byte native leaf and records it under `ledger.leaf_ranges`. It has no `RUNTIME_FUNCTION` record. The previous NC.3B.3B encoder and NC.3B.3C final PE integrator resolved handler targets only through `ledger.functions`. Therefore the C1 leaf could not be selected as a real EHANDLER `HandlerRVA`. C1's direct callback ABI suite did not exercise that metadata path.

## Contract

Only `SharnouSehPersonality` may be admitted through the native-leaf branch. Admission requires all of the following:

- The native personality manifest uses schema 1/profile `SHARNOU-WIN64-SEH-PERSONALITY-LEAF-V1`, identifies an AMD64 Windows-x64 DynamicLibrary, and has the same exact source commit as the ownership ledger.
- The manifest .text RVA, byte size and SHA-256 match the current linked image and ownership ledger.
- Exactly one manifest export and exactly one ownership-ledger leaf have the symbol `SharnouSehPersonality` and kind `native_seh_personality_leaf`.
- The manifest offsets, extent and RVA match the ledger leaf range and current .text bytes.
- The callback bytes are exactly `B8 01 00 00 00 C3` (`mov eax, 1; ret`), with SHA-256 binding. The leaf's ownership properties include `no_call`, `no_stack_adjustment`, `no_nonvolatile_clobber` and `win64_native_leaf`.
- The EHANDLER owner remains an ordinary function in `ledger.functions` and owns the real `.pdata` range. The personality leaf is never inserted into `.pdata`, and it must not overlap any .pdata-owned function range.
- All dispatch, filters, catch transfer, cleanup, CPUID and XGETBV manifest flags remain false.

Ordinary owned function targets retain their previous behavior. Arbitrary leafs, including `SharnouSehAbiProbe` and `SharnouSehStackProbe`, do not receive the exception.

## Implementation

1. `Stage0/NC3B3BUnwindEncoder.ps1` accepts an optional native-personality manifest path. When the handler map names the special personality symbol, it verifies the manifest, source/image binding, leaf ownership properties and exact .text bytes before computing HandlerRVA.
2. `Stage0/NC3B3CPeExceptionIntegrate.ps1` independently validates the same allow-listed target against the final linked PE's raw .text bytes. It does not rely on the encoder's JSON as authority and rejects leaf overlap with an ordinary runtime-function range.
3. `Stage0/SharnouCompiler.ps1` passes the already-generated native personality manifest to both stages. The default/no-personality path remains unchanged.
4. `Tests/Test-NC3B4C2AHandlerLeaf.ps1` builds a native test DLL where a normal owner function carries EHANDLER and targets the C1 personality. The owner uses a real `.pdata` record; HandlerData is the exact 32-byte, zero-scope `SHAR_EH_DATA_V1` payload; the callback remains a six-byte .text leaf with no .pdata entry.
5. `Tests/NC3B4B3IndependentSEHVerifier.py` independently verifies the final PE, source ledger, native manifest, HandlerRVA, zero-scope HandlerData and no-.pdata leaf rule. Its mutation cases reject malformed/stale manifests, changed .text bytes, arbitrary ABI/stack probe leaves, missing manifests and altered leaf offsets/RVAs/hashes.
6. `.github/workflows/nc3b4c2a-personality-leaf-handler.yml` reruns the C1 and B1-B4.4/NC.3B.3F predecessor gates on the exact candidate head, runs the C2A fixture, performs independent verification, and binds artifacts to the exact head.

## Acceptance criteria

C2A is accepted only after both exact-head push and pull-request Windows x64 qualification pass without skipped required steps. Evidence must include:

- The exact candidate SHA and workflow SHA.
- The native manifest, ownership ledger, HandlerMap, ScopeMap, unwind manifest and raw final DLL.
- The final PE exception directory and `.pdata` owner range.
- The final PE HandlerRVA equal to the independently calculated personality leaf RVA.
- The exact 32-byte zero-scope HandlerData payload and its hash.
- Proof that the personality leaf is absent from every .pdata RUNTIME_FUNCTION range.
- The independent B3 verifier report and its adversarial mutation rejection count.
- C1 direct-ABI, B1/B2/B3/B4.4 and NC.3B.3F predecessor regressions on the same exact source head.

## Strict boundary

This gate only admits a validated handler address in metadata. It does not call `RaiseException`, prove OS dispatcher invocation, execute the personality under the dispatcher, select a catch target, perform unwind transfer or cleanup, own exception objects, rethrow, or establish cross-module propagation. `native_dispatch_enabled` remains false. C2B and C2C remain separate required gates; C3 cannot start until C2A, C2B and C2C all pass.
