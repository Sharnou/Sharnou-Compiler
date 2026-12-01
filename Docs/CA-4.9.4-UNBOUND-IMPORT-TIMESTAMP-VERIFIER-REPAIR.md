# CA-4.9.4 - Stage0 Unbound Import Timestamp Verifier Repair

**Status: repair candidate; exact-head Windows qualification pending.**

## Evidence basis

CA-4.9.3 completed on exact commit **256f109b309898e34c12ed65fcd2e189b3f3d5f3**, Windows run **46607268288**, Windows PowerShell **5.1.26100.33822**. Its audit enumerated 11 non-null import descriptors. Every baseline descriptor had TimeDateStamp=0 and ForwarderChain=0. The unchanged verifier accepted all 44 isolated non-null metadata probes: both fields set independently to 1 and 0xFFFFFFFF on every descriptor. It rejected both nonzero null-terminator controls.

The CA-4.9.3 artifact ID is **15467031356** and its ZIP SHA-256 is **d5b7a51429daf31cfb4a23cfc7296f076c6f9b4f1cd603a284e8e44883a833b3**. The extracted audit report SHA-256 is **97a03bf76a6b7cf2e555c549206ba8363ea3ffa056db3621aabc0ccf07425916**; CA-4.9.4 pins this report hash and every retained PE hash. Its 49 members contain the report, 47 report-case PE files, and the retained compiler-output baseline.exe copy. The full archive inventory and every case PE length/SHA-256, changed-byte offset and target DWORD value were independently checked.

## Confirmed Stage0-profile violation

Stage0 emits an unbound import profile: its non-null descriptors have TimeDateStamp=0; on-disk IAT entries match their import lookup entries; and the PE verifier rejects a nonzero Bound Import data-directory entry as unsupported. CA-4.9.3 mutated only the timestamp DWORD while preserving the unbound IAT and all other image bytes. The unchanged verifier accepted those images. That is a genuine Stage0-profile gap: it accepts binding metadata while its supported profile remains unbound and has no bound-import-directory support.

Microsoft's PE Format describes the import descriptor timestamp as zero until the image is bound and as the imported DLL's timestamp after binding. This repair is a restriction on Sharnou's documented unbound Stage0 profile, not a universal claim that all PE import descriptors must always have zero timestamps. See Microsoft PE Format, Import Directory Table (IMAGE_IMPORT_DESCRIPTOR).

## Narrow repair

For every non-null IMAGE_IMPORT_DESCRIPTOR, require TimeDateStamp == 0. Reject a nonzero value with an indexed diagnostic including the offending DWORD. Preserve the existing null-terminator all-zero validation unchanged. Do not change the compiler emitter or historical archives.

Both values from the audit matrix are rejected in this profile:
- 0x00000001: nonzero timestamp;
- 0xFFFFFFFF: bound-import timestamp sentinel, not an unbound descriptor timestamp.

## ForwarderChain is deliberately not restricted

The PE Format defines ForwarderChain as an index to the first forwarder reference. WinNT-compatible structure declarations document 0xFFFFFFFF as the no-forwarders sentinel. A blanket nonzero rejection would be overbroad. CA-4.9.3's ForwarderChain=1 mutation did not supply or validate a corresponding bound-forwarder chain, so that observation does not establish a universal invalidity rule. CA-4.9.4 must preserve 0xFFFFFFFF and add no new ForwarderChain == 0 constraint. Non-sentinel forwarder-chain semantics remain outside this repair.

The inherited CA-4.9.1 matrix already verifies that a nonzero Bound Import data-directory entry is rejected by the Stage0 profile. CA-4.9.4 checks that exact inherited negative control before making the timestamp-policy assertion.

## Regression and provenance

The workflow uses the immutable pre-repair CA-4.9.3 artifact from run 46607268288, then runs the current CA-4.9.1 and CA-4.9.2 matrices, and finally CA-4.9.4 adjudication against the retained CA-4.9.3 images. CA-4.9.3 is not regenerated with the repaired verifier. CA-4.9.4 independently re-verifies every archived PE using the repaired verifier and also compiles a fresh clean Stage0 baseline.

It verifies:
- CA-4.9.1 83/83 and its nonzero Bound Import directory rejection;
- CA-4.9.2 17/17;
- every CA-4.9.3 archived PE hash and file length, all changed byte offsets, and the mutated DWORD before/after value;
- all 22 nonzero timestamp mutations reject with the new descriptor-indexed diagnostic;
- all 11 ForwarderChain=0xFFFFFFFF controls remain accepted;
- all 11 ForwarderChain=1 observations are retained without a new policy assertion;
- the clean Stage0 image is accepted and both null-terminator controls retain their previous rejection.

No mutated executable is run. The report binds exact commit/run, runner OS, PowerShell version, compiler/verifier/fixture/test hashes, inherited report hashes, archive case results and the fresh baseline hash. CA-4.9.1, CA-4.9.2, CA-4.9.3, H.4.0, E.3.2 Fix1 and the original historical replay remain separately reported.

## Historical and release controls

- E.3.2 Fix1 remains 83 executed / 83 passed / 0 failed / 0 skipped.
- Original M1-M6 remains separately 79 executed / 36 passed / 43 failed / 0 skipped, with the original import-table failure preserved.
- No archived executable, compiler baseline, frozen report, or historical archive is replaced.
- PR is draft/open; no default-branch merge, promotion, baseline replacement or release is authorized.

## Acceptance

The exact-head Windows push and pull-request runs must complete successfully. The pinned CA-4.9.3 47-case report and 49-member archive must pass independent hash review. CA-4.9.4 must independently re-run every archived mutation, pass the fresh Stage0 positive control, reject every nonzero timestamp case, accept the 11 no-forwarders sentinel cases, preserve the 11 forwarder-index observations without adding a blanket restriction, and retain both null-terminator rejections. Inherited CA-4.9.1/4.9.2 and all H.4.0/E.3 historical-provenance gates must remain intact.
