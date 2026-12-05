# NC.3B.4C.1 — Native Windows x64 SEH Personality ABI

**Status:** WINDOWS CI PASS — 41 PASS / 0 FAIL; PR #172 OPEN / DRAFT / UNMERGED  
**Qualified parent:** NC.3B.4B.4, `0458c4d8ae2fa0df10815b0062b45519cd368e59`  
**Base branch:** `nc/nc-3b-4b-4-windows-rtlvirtualunwind-qualification`  
**Target:** genuine leaf `PEXCEPTION_ROUTINE` export and directly invoked Windows-x64 ABI probe.

## Objective

Generate and qualify the first Sharnou-native Windows x64 SEH personality entry point with this callback ABI:

```c
EXCEPTION_DISPOSITION SharnouSehPersonality(
    PEXCEPTION_RECORD ExceptionRecord,   // RCX
    ULONG64 EstablisherFrame,             // RDX
    PCONTEXT ContextRecord,               // R8
    PDISPATCHER_CONTEXT DispatcherContext // R9
);
```

Return is a 32-bit `EXCEPTION_DISPOSITION` in EAX. The only implemented disposition is `ExceptionContinueSearch = 1`. This is deliberately fail-closed: no catch is claimed and no callback pointer, dispatcher state, or borrowed Windows structure is dereferenced or retained.

## Opt-in compiler profile

`Stage0/SharnouCompiler.ps1 -EnableNativeSehPersonality` is permitted only for `-OutputKind DynamicLibrary`. It appends three compiler-owned, fixed machine-code leaf exports:
- `SharnouSehPersonality`: `mov eax,1; ret`, the only admitted personality result.
- `SharnouSehAbiProbe`: returns XOR of the low 32-bit values in the four Windows x64 argument registers, proving RCX/RDX/R8/R9 placement and EAX return.
- `SharnouSehStackProbe`: verifies entry RSP alignment (RSP mod 16 = 8) and writes/reads four distinct 64-bit sentinels at shadow-space offsets +8, +0x10, +0x18, and +0x20. The four qword accesses cover the complete 32-byte caller-provided shadow area, not merely the low DWORD of each 8-byte slot.

Each leaf performs no calls, does not adjust RSP, and does not clobber nonvolatile registers. These leaves have no `.pdata` record because they make no stack changes and save no nonvolatile registers. They are listed in the ownership ledger's leaf ranges and checked against exact byte sequences by the independent NC.3B.3A ownership verifier.

The compiler writes a closed native-personality manifest. The fixture's ordinary Sharnou language export remains a normal owned nonleaf with its existing unwind metadata. A separately compiled no-opt-in DLL proves its entry offset, code-range digest, and Flags-0 UNWIND_INFO bytes remain identical. The default compiler profile does not emit the native personality manifest or exports.

## Native ABI qualification

The Windows AMD64 test:
1. Independently parses the PE export table, .text RVA and raw bytes.
2. Loads the generated DLL with `LoadLibraryW` and resolves exports using `GetProcAddress`.
3. Directly invokes the personality export through a Win64 unmanaged delegate and confirms EAX returns `ExceptionContinueSearch`.
4. Calls the ABI probe with varied 64-bit sentinels to prove all four argument-register slots and return width.
5. Calls the stack probe repeatedly to prove 16-byte entry alignment and accessible 32-byte caller shadow space.
6. Verifies the normal function's ownership/unwind metadata, PE section permissions, code digests, and clean unload.
7. Rejects the option on executable output, a source symbol collision, and any attempt to bypass the ordinary owned DLL export baseline.

The C1 test is a direct function-pointer ABI test. It does not invoke Windows exception dispatch.

## Hard boundaries

- No call to `RaiseException`, `RtlDispatchException`, vectored exception APIs, or any undocumented dispatcher entry point.
- No generated filter, catch transfer, termination handler, cleanup execution, exception-object lifetime, rethrow, nested exception support, or collided unwind.
- The personality routine always returns ContinueSearch; it does not read `EXCEPTION_RECORD`, `CONTEXT`, or private `DISPATCHER_CONTEXT` layouts.
- `dispatcher_invocation_enabled=false` and `native_dispatch_enabled=false` are mandatory.
- No CPUID or XGETBV emission/execution, default-branch promotion, merge, or release.

## Exact-head qualification record

- Candidate/source/workflow SHA: `3e7d0217ab40f48404d91a00fcd04c31c10c0e01`.
- Windows workflow run [47464161081](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/47464161081), job `145496809248`: SUCCESS.
- Evidence: 41 PASS / 0 FAIL; `PASS_WINDOWS_NATIVE_SEH_PERSONALITY_ABI`.
- Direct personality ABI calls: 6; ABI register-probe cases: 3; stack-probe calls: 12, with 32 bytes / four qword shadow-space slots verified.
- Artifact ID `15908777508`; SHA-256 `fc67c60febbf3316a0de961e5e6992867e87043009e927e2a92dc3ff2ad26cd8`.
- C1 report SHA-256 `655787f05a302648ebe410516c049a65b9f0e5250e0af804b9faad7b6c7855f4`.
- Inherited same-head suites: B1 46/46; B2 74/74; B3 32/32 with 22 mutation rejections; B4.4 42/42; NC.3B.3F aggregate acceptance passed. No required predecessor step was skipped.
- This evidence is direct function-pointer ABI qualification only. It does not prove OS dispatcher invocation; `dispatcher_invocation_enabled=false` and `native_dispatch_enabled=false` remain mandatory for C1.

## Exit evidence

Exact-head Windows AMD64 push and pull-request runs must independently pass with zero failed or skipped tests. Evidence must bind source and workflow SHA to the exact candidate and prove direct callback invocations, argument-register probe results, RSP/shadow-space behavior, exact native leaf bytes, no dispatcher invocation, no RaiseException call, and preserved NC.3B.4B.4 / NC.3B.3F regressions.

Only after C1 exact-head qualification and review can NC.3B.4C.2 begin real Windows exception-dispatch invocation.
