# CA-1 — PE verifier IAT and import-descriptor hardening

**Audit campaign:** CA-2026-11-30  
**Repair milestone:** CA-1.1  
**Verifier branch:** `devagent-peverifier-iat-fix-20261130` (PR #79)  
**Stage0 companion branch:** `devagent-stage0-iat-array-layout-fix-20261130` (PR #80)  
**Parent audit PR:** #78  
**Related issue:** #77  
**Status:** CA-1.1 verifier hardening + CA-1.2 Stage0 FirstThunk layout repair — exact-head Windows qualification PASS.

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

## 5. Exact-head Windows qualification — PASS

The verifier hardening and the separately scoped Stage0 generator correction were tested together at exact source head:

`b1fb9a703e44a691d76726d5472444bd68dfcd2e`

Both exact-head Windows events passed:
- Push [46387172493](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46387172493) — SUCCESS.
- PR [46387209850](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46387209850) — SUCCESS.

The Stage0 defect exposed by the verifier was descriptor index 7's USER32 `IsWindow` FirstThunk `[.idata+0x168, .idata+0x178)` overlapping descriptor index 8's KERNEL32 process-query FirstThunk beginning at `.idata+0x170`. PR #80 moved the latter group to `.idata+0x178` and synchronized all native-smoke, typed-API, import-set and standard-library symbol-offset mappings. The process-query group now occupies `[0x178,0x1A0)`; Ws2_32 remains at `0x1A0`; unwind imports remain at `0x1B0`.

CA-1 post-fix mutation test result:
- **119 assertions passed**.
- Clean Stage0 compiler-produced PE accepted.
- All five malformed mutations rejected with their expected specific diagnostics.
- Observation JSON records `clean_baseline_accepted=true`, `malformed_images_tested=5`, `malformed_images_accepted=0`.

Post-fix artifact [15361222219](https://github.com/Sharnou/Sharnou-Compiler/actions/runs/46387172493/artifacts/15361222219):
- 9,783 bytes; SHA-256 `c5402c6e1c349732be6038bff44f508a61902788647036a22396c3368a8406e8`.
- Baseline PE `AuditBaseline.exe`: 8,704 bytes; SHA-256 `c43ec6a671c47110114ea40e099c99e28ec3d7ab1dd02611a21e9a3fac470aff`.
- Five mutated PE files and `pe-verifier-iat-integrity-observations.v1.json`.

Independent read-only PE parsing of the downloaded baseline confirmed AMD64/PE32+, 11 import descriptors, fully zero descriptor terminator at RVA `0x375C`, import directory `[0x3680,0x3770)`, IAT directory `[0x3070,0x31D0)`, 33 API imports, 11 FirstThunk arrays fully backed and pairwise disjoint, each IAT qword equal to its lookup qword, and each IAT ending with a zero qword terminator. The 5/5 mutation report also records each intended rejection diagnostic.

The same workflow ran:
- H.4.0-B Windows stack-probe/unwind regression — PASS.
- E.3.2 frozen candidate replay — **83 executed, 83 passed, 0 failed, 0 skipped**.
- Original unmodified M1-M6 historical replay — 79 executed, 36 passed, 43 failed, 0 skipped, preserved separately.

CA-1.1 verifier logic (PR #79) and CA-1.2 Stage0 emitter fix (PR #80) are separate source changes and separately reviewed pull requests; both remain OPEN / DRAFT / UNMERGED. The combined candidate is Windows-qualified, but default-branch integration, frozen-baseline promotion and release remain unauthorized.
