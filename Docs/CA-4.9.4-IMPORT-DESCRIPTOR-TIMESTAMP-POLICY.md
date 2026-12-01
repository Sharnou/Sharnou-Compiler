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


## CA-4.9.4.1 - Evidence report semantics correction

The v2 report distinguishes test cases from actual mutated PE files. For the qualified 11-descriptor image, the expected inventory is:

- 47 total cases.
- 46 mutated PE files.
- 1 unmodified positive control (the clean Stage0 baseline).
- 23 verifier-accepted cases and 24 verifier-rejected cases.

The report computes these counts from the recorded case inventory and independently checks the expected matrix cardinality: four mutations per non-null descriptor (two timestamp values and two ForwarderChain observations), plus two null-terminator guard mutations. The positive control is counted separately and is not described as a mutation.

Every case now records its retained filename, mutation classification, changed-byte count, and SHA-256. Before writing the report, the test reopens every retained case file and verifies its size and SHA-256 against the corresponding case record. The report also records before/after SHA-256 values for the four audit inputs (Stage0 compiler, verifier, source fixture, and test driver) and requires them to remain unchanged during execution.

The previous hard-coded historical-reference booleans are removed. The v2 report instead states `NOT_INSPECTED_OUT_OF_SCOPE` for the H.4.0-E.3.2 and historical M1-M6 references, explicitly recording that this test does not locate, read, hash, or write those references and makes no integrity conclusion about them. This avoids presenting an unperformed hash comparison as proof of unchanged historical evidence.

The report schema and filename are upgraded to `ca4-9-4-import-descriptor-timestamp-policy.v2` and `ca4-9-4-import-descriptor-timestamp-policy.v2.json`. The test output remains under the dedicated `Build/CA494ImportDescriptorTimestampPolicy` directory. No PE verifier logic, timestamp policy, ForwarderChain behavior, null-terminator guard, or historical baseline is changed by this reporting correction.
