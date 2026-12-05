# NC.3B.4C.3.2.2-B — Nonleaf callback-to-helper ABI

**Status:** SPECIFICATION GENERATED; IMPLEMENTATION NOT STARTED; WINDOWS QUALIFICATION NOT RUN  
**Accepted prerequisite:** C3.2.2-A qualified exact head `b832901842269240d193aaad69817c164109a597` (PR #201 remains OPEN / DRAFT / UNMERGED).  
**Implementation branch:** `nc/nc-3b-4c-3-2-2b-nonleaf-callback-helper-abi`  
**Scope:** B only. This gate proves a distinct nonleaf callback can call one compiler-owned helper under the Windows x64 ABI and unwind metadata rules. It does not authorize an OS-mediated transfer.

## 1. Objective

Add a separate, opt-in nonleaf personality callback path that forwards the four Windows x64 SEH callback arguments to one Sharnou-owned helper, receives a 32-bit `EXCEPTION_DISPOSITION` in EAX, and returns it unchanged. Keep the existing C1 leaf personality and the C3.2.2-A owner-local landing contract unchanged.

The intended logical signatures are:

```c
EXCEPTION_DISPOSITION SharnouSehPersonalityNonleaf(
    PEXCEPTION_RECORD ExceptionRecord,   // RCX
    ULONG64 EstablisherFrame,             // RDX
    PCONTEXT ContextRecord,               // R8
    PDISPATCHER_CONTEXT DispatcherContext // R9
);

EXCEPTION_DISPOSITION SharnouSehPersonalityHelper(
    PEXCEPTION_RECORD ExceptionRecord,   // RCX
    ULONG64 EstablisherFrame,             // RDX
    PCONTEXT ContextRecord,               // R8
    PDISPATCHER_CONTEXT DispatcherContext // R9
);
```

These are compiler-owned test-profile symbols, not a production dispatcher implementation. The helper's only permitted result in this gate is `ExceptionContinueSearch = 1`.

## 2. ABI contract to implement

1. Callback entry follows the Microsoft x64 ABI: RSP mod 16 = 8; the return address is at [RSP]; the caller-provided 32-byte home/shadow area is [RSP+8, RSP+0x27].
2. Before issuing its helper CALL, the callback must reserve at least 0x28 bytes: 32 bytes of helper shadow space plus 8 bytes to restore 16-byte pre-CALL alignment. The callback's RSP immediately before CALL must be 16-byte aligned; the helper observes entry RSP mod 16 = 8.
3. Preserve the four incoming argument values exactly across the forwarding boundary: RCX, RDX, R8 and R9 at helper entry must equal the callback's corresponding entry values. The callback must not retain or dereference the pointed-to Windows records.
4. The helper returns a 32-bit disposition in EAX. The callback returns that value unchanged. The only accepted value is 1; any other result is a test failure and must fail closed.
5. The callback's stack allocation, any nonvolatile-register saves, prologue/epilogue, and unwind codes must be emitted by Sharnou and represented by exactly one correct `.pdata` / `.xdata` RUNTIME_FUNCTION record. The helper must have independently verified ownership and valid unwind metadata if it is nonleaf. No fabricated unwind row for a true leaf.
6. The implementation must use a real direct relative call or a fully verified indirect call target. The raw final PE verifier must decode the callback instructions, calculate the effective stack intervals and call target, and independently decode its unwind information.
7. The test-only profile must be opt-in and limited to DynamicLibrary. The no-opt-in image, C1 leaf callback bytes, C3.2.2-A static landing contract and inherited output determinism must remain unchanged.

The expected minimal callback frame, if no nonvolatile registers are needed, is `sub rsp, 0x28; call helper; add rsp, 0x28; ret`. This is a design baseline, not permission to hard-code bytes without reconciling the compiler's existing code-generation and unwind encoders. Its unwind metadata must correctly describe the actual prologue allocation and code offsets.

## 3. Implementation work

- Add a dedicated opt-in switch and closed manifest for the nonleaf callback/helper profile; reject symbol collisions, unsupported output kinds, duplicate helper targets and malformed manifests.
- Emit callback and helper as distinct owned functions. Keep the C1 leaf callback separate and byte-identical.
- Extend the compiler ownership ledger and final PE integration so the callback's nonleaf function range, unwind record, helper call target and manifest all bind to the same source SHA and final PE.
- Generate correct AMD64 UNWIND_INFO for the actual callback prologue. Verify code offsets, allocation size, flags, frame register state, alignment, epilogue and absence of unsupported handler/chain flags.
- Add a Windows native harness that directly invokes the generated nonleaf callback using a valid Win64 function-pointer signature and a controlled four-argument sentinel fixture. The helper records the four values, returns 1, and the callback's return is checked.
- Add stack probes at both callback and helper boundaries. Verify entry alignment, exact 0x20-byte shadow-space accessibility, non-overlap with saved state, balanced RSP restoration and preservation of required nonvolatile registers.
- Independently parse raw PE32+, exports, sections, .pdata, .xdata, ownership ledger, manifest and actual instruction bytes. Do not share validator implementation between emitter and independent verifier.
- Add adversarial mutations for wrong argument register, corrupted call displacement/target, incorrect stack reservation (0x20, 0x27, 0x30 or unbalanced), misaligned pre-CALL RSP, corrupted unwind allocation/opcode/CodeOffset, missing/duplicate .pdata, helper target outside owned executable code, stale manifest/source SHA, altered C1 bytes, and default-profile drift.
- Preserve all inherited C3.0/C3.1/C3.2.1/C3.2.2-A evidence and rerun required predecessor suites on the exact candidate head.

## 4. Required evidence and qualification

A closed versioned evidence schema must bind:
- exact source SHA, workflow SHA, runner OS/build/architecture and SDK identity;
- final PE SHA-256, section map, export/import inventory and function ownership;
- callback/helper symbol RVAs and ranges;
- raw callback/helper bytes and decoded instruction boundaries;
- callback and helper entry RSP modulo 16, pre-CALL RSP modulo 16, shadow-space interval, allocation interval and stack restoration;
- all four input values observed by the helper and callback return EAX;
- callback .pdata/.xdata record and independently decoded UNWIND_INFO;
- positive and negative test totals, mutation IDs and expected/actual decisions;
- inherited prerequisite outcomes and artifact inventory.

Both Windows Server 2025 AMD64 push and pull-request workflows must pass on the same exact source SHA with zero failed or skipped required steps. Download both artifacts, inspect every report and final PE, independently rerun the raw-PE verifier, and recompute ZIP and member SHA-256 values before acceptance. A green workflow badge alone is insufficient.

## 5. Hard safety boundary

The following remain **DISABLED / NOT RUN** throughout B:
- `RtlUnwindEx` invocation;
- modification of either borrowed `CONTEXT` record;
- OS-mediated control transfer or catch landing execution;
- catch selection changes, cleanup/UHANDLER execution or exception-object lifecycle;
- `RaiseException`, `RtlDispatchException`, VEH or undocumented dispatcher entry points;
- CPUID and XGETBV.

Direct invocation of the nonleaf callback is an ABI harness only. It is not proof of OS callback dispatch or unwind transfer. Do not enable C3.2.2-C until A and B have each passed independent exact-head qualification and both artifact pairs have been inspected and hash-verified.

## 6. Exit criteria

B is accepted only when implementation, independent raw-PE verification, adversarial rejection, direct Windows ABI execution, inherited regression replay, same-head push/PR qualification and independent artifact inspection all pass. Otherwise B remains BLOCKED and C stays unauthorized.

**Next successor after B:** C3.2.2-C — OS-mediated transfer integration and child-process supervision. C is a separate authorization gate and must not be implemented or executed as part of B.
