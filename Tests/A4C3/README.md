# A4-C.3 Windows verification fixtures

This directory is a compiler-source and emitted-image verification suite. It does not enable native-memory access.

## Positive fixture

`PositivePointerConstruction.sharnou` exercises three narrowly scoped forms:

- `&local_value` constructs `NativePointer<I32>` only from an exact compiler-owned `Integer` stack object.
- `&"C3_STATIC_DATA_PROVENANCE_SENTINEL"` constructs `NativePointer<U8>` to compiler-owned, NUL-terminated static data.
- Pointer aliases and synchronous internal-function arguments preserve pointee identity, owner scope, function/frame identity, and provenance.

The Windows runner independently reads the produced PE, checks the AMD64/PE32+ headers and final sections, resolves the export and relative call targets, decodes the actual frame/RIP-relative LEA instructions, verifies full-width pointer stores and parameter homing, recomputes source slot positions and stack-frame sizes, and inspects the relocation block. It also recomputes image, `.text`, function-range, ledger, and fixture digests.

## Typed null boundary

The compiler parses only explicit `null<NativePointer<U8>>` and `null<NativePointer<I32>>`. A null expression is valid only as a direct argument to a registered native-import parameter whose compiler-owned signature explicitly says `Nullable=true`. It cannot initialize or be assigned to a local. The current A4 native-import registry has no nullable native-pointer parameter, and the four A4-C.2 memory signatures remain descriptor-only and non-executable. Therefore this candidate must demonstrate fail-closed diagnostics for unsupported null contexts; it must not create a synthetic nullable import or weaken the accepted C2 manifests to manufacture a positive null case.

## Explicitly prohibited

No integer/pointer casts or round-trips, numeric or absolute addresses, pointer arithmetic or subtraction, generic dereference, pointer returns, global pointer storage, callback or asynchronous use, retained native objects, `NativeBuffer` layout/indexing, OS-handle reinterpretation, or native-memory probe execution is introduced.

A green workflow is candidate evidence only. A4-C.3 remains unqualified until its exact-head Windows logs and artifacts have been inspected independently against the milestone acceptance criteria.
