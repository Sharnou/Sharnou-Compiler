# NC.3B.4B.1 — EHANDLER/UHANDLER Encoder Integration

**Status:** implementation candidate; exact-head Windows qualification required  
**Parent:** qualified NC.3B.4A exact head `08613f9eced7229d7c6a4caf68aaa546e0f31b4c`  
**Target:** Windows AMD64 / PE32+ / Version-1 `UNWIND_INFO`

## Objective and boundary

Add opt-in emission of the Version-1 EHANDLER and UHANDLER flags and image-relative HandlerRVA. Preserve the complete existing Flags-0 encoding, sidecar v1 schema, PE output layout, import/export/relocation tables, and frozen regressions.

This milestone is encoder and structural-link integration only. It does not implement a Sharnou personality, serialized `SHAR_EH_DATA_V1`, catch/cleanup scopes, exception object lifetime, rethrow, OS dispatcher execution, or handler invocation.

## Encoding

The low three header bits remain Version 1. The upper Flags field is restricted to:

| Flags | First byte | Meaning |
|---:|---:|---|
| 0 | 0x01 | Existing qualified Flags-0 profile |
| 1 | 0x09 | EHANDLER |
| 2 | 0x11 | UHANDLER |
| 3 | 0x19 | EHANDLER and UHANDLER |

CHAININFO (4), CHAININFO combinations (5–7), and unknown flag masks are rejected.

The four-byte HandlerRVA follows the unwind-code array rounded to an even number of 2-byte slots:

`HandlerRvaOffset = 4 + 2 * (CountOfCodes + (CountOfCodes mod 2))`

It is a nonzero unsigned little-endian 32-bit image-relative RVA, never a file offset, absolute VA, or process pointer. An explicit, closed handler-map v1 resolves each mapped unwind function symbol and handler target symbol to exact owned functions in the same linked image. The target RVA is `.text.RVA + target.code_start_offset`, checked for unsigned 32-bit range and executable-section residency.

The PE linker validates the raw extension against manifest v2 and the source ownership ledger, emits the same bytes into `.xdata`, and writes link-map v2 provenance. The PE verifier checks the handler extension length, nonzero RVA, and unique same-image executable-section resolution.

## Frozen compatibility

- No handler map: preserve manifest schema v1, encoder profile `AMD64_UNWIND_INFO_V1_FLAGS_ZERO`, header byte `0x01`, and record bytes without an appended handler extension.
- Handler map: emit manifest v2 and link-map v2. The existing v1 schemas are unchanged.
- Mixed test image has EH-only, UH-only, both-flags and Flags-0 records. The untouched Flags-0 function must be byte-identical to its no-map separately compiled baseline.
- Existing 3B.3B golden vectors remain immutable; EH/UH vectors are additive.
- No code bytes, runtime-function ranges, image sections, imports, IAT, exports, relocations or legacy data directories may drift.

## HandlerData and dispatch exclusion

Windows HandlerData begins immediately after HandlerRVA. This milestone does not yet serialize that opaque language-specific data. V2 outputs are marked `handler_data_profile=PENDING_NC3B4B2` and `native_dispatch_enabled=false`. Test targets are ordinary owned function entry points, **not genuine Windows exception-handler routines**. Do not invoke or claim native dispatch using these fixtures.

NC.3B.4B.2 serializes the bounded `SHAR_EH_DATA_V1` payload; 4B.3 independently verifies it; 4B.4 qualifies `RtlVirtualUnwind` Handler/HandlerData behavior. Actual Windows exception dispatch belongs to 4C.

## Acceptance

Exact-head Windows qualification must cover Flags-0 byte equality; EH-only, UH-only and combined masks; CountOfCodes 0, odd/even and 255 boundary arithmetic; rejection of CHAININFO and masks 5–8; invalid/duplicate symbols and targets; sidecar/raw PE equality; executable image-relative handler RVA verification; unchanged inherited baselines; zero skipped tests; and exact source/workflow commit binding.

Passing 4B.1 authorizes only opt-in EH/UH metadata emission. It does not authorize native dispatch, merge, release, default-branch promotion, CPUID or XGETBV.
