# NC.3B.4C.3.2.2-B.1 — Distinct 64-bit pointer parameter ABI

**Status:** IMPLEMENTATION CANDIDATE PRESENT; exact-head Windows qualification pending  
**Parent:** NC.3B.4C.3.2.2-B, issue #202 / PR #203  
**Scope:** a typed, opaque pointer value for Sharnou-owned function calls; not a complete public C ABI.

## Contract

The source keyword \`pointer\` introduces a distinct frontend type named \`Pointer\`. It is not an alias for \`Integer\` and it is not the existing \`String\` aggregate.

- A Pointer value is a single unsigned-width 64-bit machine value held in a GP register.
- Function parameters and arguments use the Windows x64 integer-argument register sequence RCX, RDX, R8 and R9. Pointer consumes exactly one register slot.
- The compiler homes and reloads the complete 64-bit value using qword memory operations. Calls stage the value in a 64-bit temporary slot and marshal it without a 32-bit intermediate.
- String remains a 64-bit data pointer plus 32-bit byte length and consumes two consecutive GP slots.
- Integer remains a 32-bit value and consumes one GP slot. Untyped legacy parameters retain their existing Integer interpretation.
- The existing four-register-slot limit remains in force. This milestone does not introduce stack-passed fifth or later arguments.

## Pointer creation and operations in this subset

\`sh_string_data(string)\` returns an opaque Pointer to the bytes of the supplied String. It exposes a pointer value for ABI testing and native helper plumbing; it does not provide general pointer arithmetic, dereference, allocation, ownership transfer or lifetime extension.

\`sh_pointer_equal(pointer, pointer)\` compares two full-width pointer values and returns an Integer boolean (0 or 1).

The test-only \`sh_abi_pointer_high32_nonzero(pointer)\` intrinsic is registered only when the existing explicit \`-EnableInternalAbiTestIntrinsics\` compiler switch is active. It verifies that bits 32–63 of an actual pointer survive calls and parameter homing. It is not part of the standard library or production language surface.

## Type safety and exclusions

Implicit conversions between Integer, String and Pointer are rejected by the existing exact-parameter type checks. Pointer cannot be printed as an Integer/String, returned through the current Integer-only function return ABI, or passed where a String pair or Integer is required. Pointer locals use qword stores/loads and preserve their type across assignment.

No pointer/integer casts, pointer arithmetic, arbitrary dereference, raw memory access, nullability semantics, ownership/lifetime model, stack arguments, varargs, FP/vector arguments, or externally exported C ABI are added here. These require separately specified and qualified work.

## Implementation paths

- \`Stage0/SharnouCompiler.ps1\`: declaration scan, parser, typed call validation, qword local storage, incoming argument homing, caller argument staging/marshalling, opaque pointer producer/equality, and test-only high-half probe.
- \`Tests/Test-NC3B4C322B1PointerAbi.ps1\`: positive generated-PE/runtime cases, raw .text encoding checks, and negative type/slot/keyword cases.
- \`.github/workflows/nc3b4c322b1-pointer-abi.yml\`: Windows Server 2025 AMD64 exact-head push and pull-request qualification, with the existing String ABI and Stage 7A regressions rerun.

## Acceptance

The Windows fixture must prove:
1. all four GP slots carry Pointer parameters as 64-bit values;
2. a real generated pointer with nonzero high 32 bits survives an end-to-end Sharnou function call and can be compared correctly;
3. mixed Integer/String/Pointer signatures preserve declaration-order slot mapping;
4. pointer locals round-trip as qwords;
5. negative conversions, illegal returns/printing, reserved type identifiers and slot overflow fail with source-located diagnostics and no output PE;
6. the existing String pointer/length test remains 11/11 and existing Stage 7A Integer/control-flow tests remain 23/23.

The generated PE and evidence manifest are hash-bound. The final evidence must record the complete 13-case pointer fixture result (4 positive gates and 9 negative cases), not a partial positive-only count. Both push and pull-request workflows must pass on the same exact source SHA, with zero failed or skipped required steps. Downloaded artifacts must be inspected and their ZIP/member SHA-256 values recomputed.

B.1 alone does not accept C3.2.2-B. The nonleaf callback, callback-to-helper preservation, six-argument quarantined callsite, ownership/unwind records, independent raw-PE verifier, live Windows dispatcher observation and the full B evidence gates remain mandatory.

## Safety

This milestone does not import or invoke \`RtlUnwindEx\`. It does not modify CONTEXT, perform OS-mediated transfer, execute a catch landing or cleanup, create/release exception objects, or enable CPUID/XGETBV. All such flags remain false / disabled / not run.
