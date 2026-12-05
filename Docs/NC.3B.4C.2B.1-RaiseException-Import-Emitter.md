# NC.3B.4C.2B.1 — Native RaiseException import and owner-frame emitter

**Status:** implementation candidate; exact-head Windows qualification required.  
**Parent:** NC.3B.4C.2A at 3f3112b69435d232c84e55b25928dd5063d5de3b.  
**Successor:** NC.3B.4C.2B.2, only after this candidate passes both push and pull-request Windows runs.

## Scope

This milestone adds a closed test-only emitter path for the Win64 RaiseException call. It does not invoke the emitted function. The purpose is to prove that Sharnou's compiler and PE writer can generate the exact four-argument native call from the same ordinary language function whose .pdata row owns the C2A EHANDLER metadata, while preserving the no-import production DLL profile.

The opt-in switch is -EnableNativeSehRaiseExceptionTest. It is accepted only with:

- -OutputKind DynamicLibrary;
- -EnableNativeSehPersonality;
- one bounded schema-v1 handler map with exactly one EHANDLER mapped to SharnouSehPersonality;
- one bounded schema-v1 zero-scope map naming the same single owner function;
- exactly one source occurrence of sh_seh_raise_test() inside that mapped exported owner.

The builtin does not exist in ordinary compilation. It is not enabled by a compiler-global environment variable.

## Native call contract

The only generated import is KERNEL32.dll!RaiseException. The compiler emits the Win64 call sequence with:

| Register | Value |
|---|---|
| ECX | 0xE0530001 — Sharnou test exception code |
| EDX | 1 — EXCEPTION_NONCONTINUABLE |
| R8D | 3 — parameter count |
| R9 | pointer to three ULONG_PTR values |

The argument vector is stored in the calling owner's own compiler-reserved stack frame:

1. ABI tag 0x534841524E4F5531;
2. pointer to a 24-byte, version-1 SENV envelope in the same frame;
3. nonzero generation cookie 0xC2B1000000000001.

The envelope header carries magic, version/header-size, total-size, flags and the generation cookie. No address from the parent test runner is passed into the child image. The parameter vector and envelope are reserved within the owner's checked frame extent.

Before the call the compiler emits sub rsp, 0x20 for the mandatory 32-byte Windows x64 shadow area; the owner frame's stack-allocation invariant preserves 16-byte call alignment. The callsite is a six-byte FF 15 disp32 indirect call whose RIP-relative target must resolve to the single IAT slot.

RaiseException is imported by the PE writer directly. No import library, external linker, assembler, or compiler is invoked. The opt-in .idata layout is fixed: one 20-byte KERNEL32 descriptor, one 20-byte null descriptor, DLL name, one import-by-name record, one ILT entry plus terminator, and one writable IAT entry plus terminator. The IAT data-directory extent is 16 bytes; the import directory extent is 40 bytes. The section characteristics are exactly 0xC0000040 (read/write initialized data, non-executable).

## Default profile isolation

Without -EnableNativeSehRaiseExceptionTest, the existing EXPORTED-1 DynamicLibrary layout is unchanged:

- import directory RVA/size = zero;
- IAT directory RVA/size = zero;
- every raw .idata byte = zero;
- .idata remains read-only and non-executable;
- SharnouPEVerify.ps1 continues to reject any imports.

The verifier's new -AllowNativeSehRaiseExceptionTestImport switch is itself restricted to DynamicLibrary and accepts only the exact single-import layout above. It is not a generic import allowance. The PE integrator forwards that explicit switch during the post-.pdata/.xdata validation; directory-preservation checks remain in force.

## Callsite provenance

The compiler emits <image>.native-seh-raiseexception-callsite.json only for the explicit opt-in path. It records the exact source/workflow head, final PE SHA-256, owner function identity and byte range, callsite code offset/RVA/raw bytes, IAT RVA, import identity, ABI arguments, envelope layout, and the existing C2A EHANDLER symbol/RVA.

The Windows test independently parses the final PE, import descriptor, ILT, IAT, import-by-name record, .idata permissions, owner .pdata row and call instruction. It also checks the call-adjacent stack reservation, raw section zero padding, and mutations to the DLL name, ILT, IAT, and API name. A separate default DLL build proves the old no-import profile remains intact.

## Acceptance gates

1. Run on native Windows Server 2025 AMD64 and bind git rev-parse HEAD to SHARNOU_EXACT_HEAD_SHA.
2. Compile the opt-in fixture with Sharnou's own Stage0/SharnouCompiler.ps1.
3. Independently verify the final post-integrator PE with Tools/SharnouPEVerify.ps1.
4. Require the C2A handler map and HandlerRVA to remain linked to the final owner.
5. Validate the C2B.1 evidence against NC3B4C2B1-RaiseException-Emitter-Evidence-v1.schema.json.
6. Run inherited B1/B2/B3/B4.4/C1/C2A and the frozen NC3B/NC3A/R2.6/R2.7 regressions at the same exact head.
7. Require both push and PR Windows workflows to pass on that identical head. No partial or stale run is accepted.

The report must explicitly retain handler_entry_observed=false, dispatcher_invocation_enabled=false, native_dispatch_enabled=false, catch_transfer_enabled=false, and cleanup_execution_enabled=false. CPUID and XGETBV remain unexecuted. An emitted callsite is not proof that Windows dispatched the exception or entered the personality.

## Explicit exclusions

This milestone does not execute RaiseException, load or run the test DLL, attach a debugger, observe first/second-chance events, invoke the personality through the OS, select a catch target, perform unwind transfer, execute UHANDLER cleanup, or define exception-object ownership. Those are separate C2B.2, C2C and later milestones.
