# CA-4.9.4 - Non-null import descriptor TimeDateStamp enforcement

## Scope

Enforce the demonstrated Sharnou Stage0 profile rule: every non-null IMAGE_IMPORT_DESCRIPTOR must have TimeDateStamp == 0 because Stage0 emits unbound imports. This is a Stage0 profile restriction, not a claim that nonzero timestamps are universally invalid in PE files.

The already-correct all-zero null-terminator guard remains unchanged. ForwarderChain is intentionally not constrained by this repair; its prior semantics and compatibility probes remain intact.

## Implementation

After identifying a non-null descriptor and validating its required Name and FirstThunk fields, the verifier reads only that descriptor's TimeDateStamp DWORD. A nonzero value fails with a descriptor-indexed diagnostic. The null-terminator branch remains ahead of this check and retains its existing full-zero validation.

## Windows qualification matrix

The dedicated Windows PowerShell 5.1 test compiles a fresh Stage0 baseline, requires the clean baseline to pass, and independently mutates each non-null descriptor timestamp to 1 and 0xFFFFFFFF. Every such mutation must reject with the exact descriptor-indexed diagnostic. It also retains ForwarderChain observations and both null-terminator guard controls. Every candidate is a one-DWORD mutation, hashed, retained, and passed only to the verifier; no mutated PE is executed.

## Acceptance boundary

- Exact-head Windows workflow must pass and upload the dedicated evidence artifact.
- Clean Stage0 PE must remain accepted.
- Every non-null descriptor timestamp mutation must reject.
- Null-terminator timestamp and ForwarderChain controls must continue rejecting with the existing diagnostic.
- ForwarderChain on non-null descriptors remains observational only; no new blanket restriction is introduced.
- Historical 83/83 and prior milestone evidence remain immutable.
- No compiler acceptance, baseline promotion, merge, or release is implied by this candidate. Independent Windows evidence review is required before acceptance.
