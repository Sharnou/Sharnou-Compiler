# CA-4.5 - Base-relocation block integrity mutation audit

**Status at source creation: PRE-FIX WINDOWS MUTATION AUDIT PENDING. Audit-only; no verifier repair is included.**

## Objective

Probe the current Stage0 PE verifier's base-relocation block contract using a fresh compiler-generated AMD64 PE32+ image. The audit must distinguish fields that the verifier already validates strictly from any semantic field that may be accepted incorrectly. It records the clean image, every mutation, exact verifier outcome/diagnostic, hashes and source immutability.

## Primary semantic mutation

The generated Stage0 image uses one 12-byte base-relocation block with a DIR64 entry for the `.rdata` ImageBase+EntryRVA anchor. A valid IMAGE_BASE_RELOCATION.VirtualAddress (PageRVA) must be aligned to the 4-KiB relocation page.

The audit constructs a coordinated two-field mutation that preserves the effective target while violating that PageRVA rule:
- Set PageRVA to `.rdata` RVA minus eight (for the current PE this is expected to be 0x2FF8 when `.rdata` begins at 0x3000).
- Set the DIR64 type/offset word to 0xA008, so PageRVA + low-12-bit offset remains exactly the original `.rdata` RVA.

This prevents the current target-equality check from rejecting the mutant for an unrelated reason. If the unchanged verifier accepts it, that is a confirmed missing PageRVA alignment invariant.

## Guard-control mutations

The same script also probes strict guards already expected from the current verifier:
1. SizeOfBlock reduced to 8, omitting the required DIR64 entry and padding.
2. SizeOfBlock changed to 11, an odd byte count.
3. Relocation type changed from DIR64 (10) to HIGHLOW (3), keeping the original target offset.

The audit expects these guard controls to be rejected by the verifier's current exact Stage0 relocation contract. A differing outcome is recorded as an additional finding, not hidden.

## Isolation and preservation

- Generate the PE using the repository's Stage0 compiler and a fixed source fixture; first require the unmodified verifier to accept it.
- Each mutation starts from a fresh byte-for-byte copy of the same baseline. No mutant is used as the source for another mutation.
- The script is read-only against Stage0, `Tools/SharnouPEVerify.ps1`, the fixture and all frozen M1-M6 reference material. SHA-256 values are recorded before and after the audit.
- The CA-4.4 verifier candidate is the unchanged pre-fix subject for this audit. No verifier changes are permitted until Windows evidence demonstrates an accepted malformed relocation block.
- The same exact-head Windows workflow reruns CA-2.2, CA-4.2, CA-4.4, H.4.0-B/C/D and the frozen E.3.2 reference; the E.3.2 result must remain exactly 83 executed, 83 passed, 0 failed, 0 skipped, while the original replay remains 79 executed, 36 passed, 43 failed, 0 skipped.

## Separate repair gate

If the verifier accepts an unaligned PageRVA while the effective relocation target remains unchanged, preserve the raw PE and report, then create a separate CA-4.6 repair PR. That repair must reject the exact accepted mutant with a stable diagnostic, keep a clean baseline accepted, and retain negative controls for malformed block size/type. Do not modify verifier code in this audit PR.

## Current disposition

CA-4.5 remains an audit-only candidate until the exact-head Windows run and raw artifact have been inspected. This audit does not declare the base-relocation verifier complete and does not authorize baseline promotion, merge, default-branch modification or release.