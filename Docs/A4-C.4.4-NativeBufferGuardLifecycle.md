# A4-C.4.4 — NativeBuffer guard initialization and lexical verification

**Parent:** A4-C.4 #245 — OPEN / NOT QUALIFIED  
**Child:** #252 — OPEN / NOT QUALIFIED until exact-head artifacts are independently inspected  
**Branch:** `a4/a4-c4-buffer-guard-lifecycle-20261216`  
**Base:** accepted C4.3 source head `fc2464a7b4a15c3b5a72ed1ce0c2dcddf02b33d0`

## Guard profile v1

The compiler pins two distinct 16-byte canary values (two 64-bit words each). The hexadecimal words are serialized as strings so the sidecar preserves all bits without JSON floating-point conversion.

| Region | Word 0 | Word 1 |
|---|---|---|
| Leading | `D15EA5E0BADC0FF1` | `4C45414447554152` |
| Trailing | `A8F0C3D2496E1B75` | `545241494C475541` |

The guard profile is versioned as `sharnou.native-buffer-guard-profile.v1`. Every 16-byte guard is initialized using two frame-relative 64-bit stores. Every verification loads both words, compares them with their immutable pattern and branches to a side-specific failure route.

A leading mismatch terminates the executable using `KERNEL32!ExitProcess(196)`; a trailing mismatch uses `ExitProcess(197)`. These paths do not fall through to the normal return or success path. The imported target is independently resolved from the PE import table and the machine-code call target must match the actual ExitProcess IAT slot.

## Lifetime coverage

The compiler records lexical scope IDs for root, explicit block, if/else and while-body scopes. For each statically declared buffer:

1. Its descriptor is zeroed at function/main entry so the generic failure path can distinguish not-yet-created objects.
2. The constructor materializes the accepted C4.3 pointer/capacity descriptor.
3. Both leading and trailing guards are initialized before execution can proceed beyond that declaration.
4. On normal lexical scope exit, both guards are checked and the descriptor is cleared exactly once.
5. On the generic runtime-failure path, every still-active descriptor is tested; active guards are checked before the ordinary runtime failure path continues.
6. Dedicated leading/trailing failure stubs are inside the owning function's code range and use the existing Win64 frame/unwind contract.

The current Sharnou language subset permits returns only at the end of a function and has no break/continue statements. The implementation covers all existing structured scope exits: standalone blocks, if/else branches, each completed while-body iteration, and root scope completion for executable entry and ordinary functions.

## Test-only corruption probe

The compiler option `-EnableNativeBufferGuardTestIntrinsics` conditionally registers exactly two source intrinsics:

- `sh_test_native_buffer_corrupt_leading(buffer)`
- `sh_test_native_buffer_corrupt_trailing(buffer)`

They require one direct NativeBuffer local identifier, resolve its stable compiler symbol ID to the current function's C4.2 object record, and write zero to only the compiler-computed first 64-bit word of the selected guard. The intrinsics are not registered unless the explicit test-only compiler switch is passed. They are inline compiler operations, not imports or exported functions.

The Windows test generates a normal executable with nested scopes and a loop, plus two fault-injection executables. The unaffected buffer is verified before the selected victim fails. The expected process exit codes are 196 and 197 respectively. Negative source fixtures verify that the hook is absent in ordinary builds and cannot target arbitrary literals, other local types or nested constructor expressions.

## Payload initialization, access boundary and detection limits

The compiler zero-initializes exactly the fixed byte capacity at each NativeBuffer local construction, using frame-relative 8-byte stores followed by an optional 4-byte store and byte-sized tail stores. It does not import memset or a new memory-probe API. The exact byte range begins at the planner payload offset and ends immediately before the trailing guard. Initialization is recorded as one payload_zero_initialize event per local object, with exact start and byte count.

The compiler exposes no user-authored payload reads or writes. There is no indexing, general dereference, pointer arithmetic, NativeBuffer-to-pointer conversion, native API borrow, callback or asynchronous retention. The independent verifier reconstructs every zero-store instruction, confirms that the last in-range byte is initialized, rejects payload loads, and rejects any other stores into payload bytes. It also verifies that the descriptor LEA points at the planner payload start.

Each source call expression is followed by a checkpoint before its result returns to source evaluation. Calls emitted by print/console statements are checkpoints too. A checkpoint skips objects whose descriptors are not active, compares both 64-bit words in each active object's leading and trailing guards, and branches to the exact side-specific failure route. The compiler preserves RAX in a reserved frame temporary while checkpoint instructions execute.

These guards are software canaries, not memory isolation, hardware red zones, page protection or a proof against every overrun pattern. The deliberate corruption tests modify only compiler-selected guard words. The maximum-capacity in-range case demonstrates that the compiler's own exact zero-initialization ends before the trailing guard; it does not expose or test a user payload-write API, and it is not a native API overrun test.

## Evidence contract

Every executable with NativeBuffer locals emits `<image>.native-buffer-guards.json` with:
- the exact source commit and output PE SHA-256;
- the ownership-ledger and .text hashes;
- guard profile v1;
- stable object/function/scope identities;
- exact-capacity payload-zero-initialization, guard initialization/verification, per-call checkpoints, descriptor reset/clear, lexical cleanup, fallback and test-corruption event ranges;
- distinct failure-label offsets and exit codes; and
- SHA-256 hashes of the compiler, profile schema and independent verifier inputs.

`Tools/Verify-A4C4NativeBufferGuardLifecycle.ps1` independently inspects the final PE32+ AMD64 image, import table, .text bytes, object/layout linkage, exact payload zero-store sequences, no payload loads or extra stores, guard store/load/compare/branch sequences, per-call checkpoint coverage, lexical/fallback cleanup, side-specific failure IAT targets, sidecar source hashes and test-hook mode. The inherited C4.3 verifier independently reconciles the stack frame, descriptor emission, stack probe, UNWIND_INFO, .pdata, .xdata and final PE.

## Acceptance boundary

Do not accept #252 or parent #245 from source presence or a green action alone. Require exact-head Windows x64 execution, all inherited C4.1–C4.3/C3/C2/A4/A4-B regressions, actual normal and fault-injection process outputs, complete artifact download, independent ZIP/member/source/PE SHA-256 recomputation, final PE/import/descriptor/guard instruction inspection and lexical control-flow coverage review.

A successful #252 child will qualify only the guard lifecycle/fault-injection scope. Parent C4 still requires an aggregate requirement mapping and independent review before it can be accepted.
