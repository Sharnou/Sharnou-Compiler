# NC.3B.4C.3.2.2-B.4 — Six-Argument RtlUnwindEx Staging

**Status:** implementation candidate on a branch stacked on qualified B.3. Windows qualification and independent artifact audit are pending. This specification and implementation do not constitute B.4 acceptance.

**Issue:** [#207](https://github.com/Sharnou/Sharnou-Compiler/issues/207)  
**B.3 predecessor:** [PR #212](https://github.com/Sharnou/Sharnou-Compiler/pull/212), qualified source head `335c54bf0c5bc8792beed713e9a3f1449e504c2e`.  
**Candidate branch:** `nc/nc-3b-4c-3-2-2b4-rtlunwindex-staging`.  
**Stacked PR base:** `nc/nc-3b-4c-3-2-2b3-callback-helper-abi`.

## Scope

B.4 introduces an explicit opt-in compiler test profile, `-EnableNativeSehRtlUnwindExStagingTest`, to add exactly one six-argument `RtlUnwindEx` callsite inside the internal `SharnouSehCallbackHelper`. The callsite is statically emitted and linked but placed inside a quarantined code island. Its execution is forbidden in this milestone.

The six Windows x64 arguments are staged in the documented ABI order:

| Position | Location immediately before CALL | Value source |
|---|---|---|
| 1 | RCX | Original callback `EstablisherFrame` pointer |
| 2 | RDX | RIP-relative address of the exact C3.2.2-A owner-local landing label (`TargetIp`) |
| 3 | R8 | Original callback `ExceptionRecord` pointer |
| 4 | R9 | Fixed 64-bit test `ReturnValue` sentinel |
| 5 | `[RSP+0x20]` | Original callback `ContextRecord` pointer (`OriginalContext`) |
| 6 | `[RSP+0x28]` | NULL `HistoryTable` |

The four original callback pointers remain opaque. B.4 does not dereference or modify them.

## Stack contract

The helper's ordinary Win64 prologue must establish `RSP mod 16 = 0` in its body. The call area is exactly 48 bytes:

- 32-byte mandatory shadow/home area at `[RSP+0x00..0x1F]`;
- stack argument 5 at `[RSP+0x20]`;
- stack argument 6 at `[RSP+0x28]`.

Thus the body and pre-CALL RSP are both 16-byte aligned (`mod 16 = 0`). The 48-byte reservation is restored after the staged call instruction. The independent test compares the actual raw instruction bytes and the stack-delta values recorded by the compiler ownership/unwind link maps; it does not trust the sidecar's alignment claims alone.

## Quarantine proof

The compiler emits an unconditional near `JMP rel32` immediately before the staged island. The target is the first normal-epilogue instruction immediately after the island. The independent ownership ledger must show exactly one compiler-owned unconditional skip edge and zero compiler-owned incoming branch/call edges into the island. The raw PE branch displacement is decoded independently and must land exactly at the resume offset. The callsite itself must decode as a six-byte `FF 15 disp32` instruction whose RIP-relative target is the unique KERNEL32.dll!RtlUnwindEx IAT slot.

This proves normal control flow skips the call island. The Windows callback probe is performed only after the static quarantine proof and invokes the exported callback with synthetic high-half pointer sentinels. It verifies that the normal callback/helper path still returns the expected B.3 observer disposition. The test never invokes the staged `RtlUnwindEx` callsite.

## Generated evidence

The compiler emits `<dll>.native-seh-b4-rtlunwindex-staging.json` with a closed schema. The Windows harness emits a second closed qualification report recording the exact source SHA, workflow event/run, final PE hash, sidecar hash, callsite RVA/bytes, imported DLL/API/IAT RVA, argument sources, stack-area contract, quarantine offsets/proof, runtime normal-path result, and all disabled safety flags.

The B.4 workflow validates both schemas and their cross-file hashes before uploading exact-head artifacts. The inherited B.1/B.2/B.3, C3.0/C3.1/C3.2.2-A, and frozen regression gates remain mandatory.

## Hard stops

B.4 does not invoke `RtlUnwindEx`, directly or indirectly. It does not invoke the Windows exception dispatcher from the new staging path; does not modify `CONTEXT`; does not transfer control; does not execute the catch landing or cleanup; and does not enable exception-object lifecycle, CPUID, or XGETBV. The inherited C3.0 import-admission probe remains separately owner-local and disabled.

A passing B.4 run proves only staged argument construction, code/PE/import ownership, exact stack discipline, and static/runtime quarantine of the callsite. It is **not** proof that the OS-mediated unwind transition works and does not authorize any later execution milestone.

## Exact-head acceptance gate

B.4 remains pending until:

1. Windows Server 2025 AMD64 push qualification succeeds on the final candidate SHA.
2. Stacked pull-request qualification succeeds on the identical final SHA.
3. All predecessor and B.4 steps pass with no skipped steps.
4. Both evidence ZIP artifacts are downloaded and independently SHA-256 checked against GitHub artifact digests.
5. ZIP members, generated PE, raw instructions, import/IAT target, ownership ledger, unwind link map, B.4 sidecar, and qualification report are inspected and cross-hashes verified.

Only then may B.4 be marked qualified. The next milestone must remain separately gated; no API invocation is authorized by B.4.
