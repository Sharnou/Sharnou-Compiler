# CA-1 — PE verifier IAT and import-descriptor hardening

**Audit campaign:** CA-2026-11-30  
**Repair milestone:** CA-1.1  
**Repair branch:** `devagent-peverifier-iat-fix-20261130`  
**Parent audit PR:** #78  
**Related issue:** #77  
**Status at source creation:** IMPLEMENTED; exact-head Windows qualification PENDING.

## 1. Pre-fix evidence

Exact-head Windows PowerShell 5.1 run [46385155224](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46385155224) compiled a clean AMD64/PE32+ image and confirmed that the unmodified verifier accepted it. The compiler-generated baseline hash was:

`98dda835084db4ccb245702659f5dafa27fa016db9f58444c1d8f26e6b92c88a`

Five independent byte mutations were then applied to fresh copies of the same baseline. The old verifier accepted each malformed image. Pre-fix artifact [15360303530](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46385155224/artifacts/15360303530) is 9,643 bytes with SHA-256:

`a22d2d3abe3b0086ba7d304f53e9986267136a2e4ccd2ed67faaa1d763a705d0`

Its machine-readable report confirms:
1. IAT data directory under-reported to eight bytes.
2. IAT data directory overlapped the import descriptor directory.
3. On-disk FirstThunk entry differed from its corresponding OriginalFirstThunk lookup entry.
4. An IAT null terminator was changed to a nonzero value.
5. Two distinct descriptors pointed to overlapping FirstThunk arrays.

The pre-fix harness reported 5/5 gaps reproduced and nine assertions passed. The original verifier source was not modified in the pre-fix run.

## 2. Repair invariants

The verifier now enforces these invariants while it parses import descriptors:

1. **Directory separation:** Import and IAT data-directory ranges must be disjoint.
2. **Eight-byte alignment:** each lookup array and FirstThunk array begins at an eight-byte-aligned RVA.
3. **Complete directory coverage:** DataDirectory[12] must contain each entire FirstThunk array, including its final zero qword.
4. **Raw backing:** the complete FirstThunk range, not only its individual entries, must map to file-backed section bytes.
5. **Array uniqueness:** no two descriptors may share or overlap any part of a FirstThunk array, including the terminator.
6. **IAT/lookup identity:** every on-disk IAT qword must match its corresponding lookup qword before Windows loader binding.
7. **IAT termination:** the qword immediately after the last API entry in each FirstThunk array must be zero.
8. **OFT=0 compatibility:** when OriginalFirstThunk is zero, FirstThunk is the lookup source as specified by the existing verifier's behavior; the same table remains valid and is still required to be bounded and terminated.

All checks fail closed through the verifier's stable `PE verification failed:` diagnostic surface. The archived historical M1-M6 verifier is not changed. The candidate hardens only the current `Tools/SharnouPEVerify.ps1`.

## 3. Mutation-test acceptance

`Tests/PEVerifier/Test-PEVerifierIatIntegrity.ps1` first builds an unmodified PE using the current Stage0 compiler and requires the current verifier to accept that clean baseline. It then mutates a fresh copy for each case above. Post-fix acceptance requires each mutation to be rejected with its specific expected diagnostic phrase; generic rejection for an unrelated corruption does not satisfy a mutation case.

The test writes `Build/PEVerifierAudit/pe-verifier-iat-integrity-observations.v1.json` with the clean baseline hash, mode, five test names, acceptance flags, and diagnostics. The workflow uploads that directory as a run artifact.

The optional `-RecordExistingGaps` mode remains available for forensic comparison, but the repair-branch workflow uses the normal post-fix mode. Its required result is:
- clean baseline accepted;
- 5/5 malformed mutations rejected for their specific intended invariant;
- 0 malformed images accepted;
- observation JSON parses back successfully.

## 4. Frozen-reference and provenance boundary

The fix branch is stacked on audit branch `devagent-compiler-audit-20261130`. It does not change:
- the original M1-M6 ZIP, sidecar or archived compiler;
- the archived verifier used by the historical E.3 replay;
- the five original Stage2/Stage4/PE-verifier/Stage5/Stage6 driver scripts;
- the E.3.2 Fix1 source or accepted artifact [15338912261](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46333190686).

The independent frozen-reference requirement remains **83 executed, 83 passed, 0 failed, 0 skipped**. The workflow also preserves the original compiler's historical 79/83 failure. Passing CA-1 does not authorize the default branch, baseline promotion, PR #76 merge, E.4, H.4.0-F, or a release.

## 5. Exact-head qualification required

The current candidate source is only qualified after Windows PowerShell 5.1 runs the modified verifier through:
- clean PE build and verification;
- all five malformed mutation cases with their specific diagnostics;
- the full unchanged E.3.2 Fix1 83-case replay;
- the unchanged original M1-M6 historical replay with its expected 79/83 failure preserved;
- evidence inventory/hash verification and independent PE byte inspection.

Do not mark CA-1 resolved from the source patch alone. The PR remains draft until the exact tested head and observation artifact are inspected.
